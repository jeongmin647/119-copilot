# -*- coding: utf-8 -*-
"""119 약물스캔 — 이미지 전처리/개인정보 가림 · Gemini 호출 · AI 응답 파싱/프롬프트 빌더.

의존: guidelines_data, pill_db.
"""
import io
import json
import re
import time
import urllib.parse

import streamlit as st
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageOps
from google import genai

from guidelines_data import (
    COLOR_OPTIONS,
    FORM_OPTIONS,
    PRIVACY_MASK_MODE_BLUR,
    SHAPE_OPTIONS,
)
from pill_db import normalize_line_value, normalize_visual_condition, simplify_drug_keyword

client = None

# ── 보안성검토: 비밀값 마스킹 · 안전한 오류 안내 ──
_MASK_PATTERNS = (
    (re.compile(r"AIza[0-9A-Za-z_\-]{8,}"), "***"),
    (re.compile(r"Bearer\s+[^\s,;\"'<>]{4,}", re.IGNORECASE), "Bearer ***"),
    (re.compile(r"([?&](?:key|api_key|apikey|access_token|token)=)[^&\s\"'<>]+", re.IGNORECASE), r"\1***"),
    (
        re.compile(
            r"((?:api[_-]?key|key|token|secret|password|passwd|authorization)\b\s*[:=]\s*[\"']?)[^\s\"',;}{]+",
            re.IGNORECASE,
        ),
        r"\1***",
    ),
    (re.compile(r"\b(?:sk|pk|ghp|gho|ghu|ghs|ghr|glpat|xoxb|xoxp)[-_][A-Za-z0-9_\-]{8,}\b"), "***"),
)


def mask_secrets(text, max_len: int = 300) -> str:
    """오류 메시지 · 로그에 섞일 수 있는 API 키 · 토큰을 가리고 한 줄로 정리한다."""
    s = str(text or "")
    try:
        secret = str(st.secrets.get("GEMINI_API_KEY", "") or "")
    except Exception:
        secret = ""
    if secret:
        s = s.replace(secret, "***")
        encoded = urllib.parse.quote(secret, safe="")
        if encoded and encoded != secret:
            s = s.replace(encoded, "***")
    for pat, rep in _MASK_PATTERNS:
        s = pat.sub(rep, s)
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", s)
    s = re.sub(r"\s+", " ", s).strip()
    if len(s) > max_len:
        s = s[:max_len] + "…"
    return s


def describe_ai_error(exc) -> str:
    """사용자 화면에는 예외 원문(스택트레이스 · 응답 본문 · 내부 경로 · 키) 대신 안전한 안내만 돌려준다."""
    low = str(exc or "").lower()
    if any(k in low for k in ("429", "resource_exhausted", "quota", "rate limit")):
        return "AI 사용량 한도에 도달했습니다. 잠시 후 다시 시도해 주세요."
    if any(k in low for k in ("401", "403", "api key not valid", "invalid api key", "permission denied", "unauthenticated")):
        return "AI API 키 또는 권한을 확인해 주세요. 관리자에게 문의해 주세요."
    if any(k in low for k in ("503", "unavailable", "overload", "high demand")):
        return "AI 서버가 일시적으로 혼잡합니다. 잠시 후 다시 시도해 주세요."
    if any(k in low for k in ("timeout", "timed out", "deadline", "시간 초과")):
        return "AI 서버 응답이 없습니다(시간 초과). 네트워크 상태를 확인한 뒤 다시 시도해 주세요."
    return "AI 판독 중 오류가 발생했습니다. 잠시 후 다시 시도해 주세요."


def init_gemini_client():
    """Streamlit Secrets의 GEMINI_API_KEY로 Gemini 클라이언트를 초기화한다."""
    global client
    gemini_key = st.secrets.get("GEMINI_API_KEY", "")
    if not gemini_key:
        st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
        st.stop()
    client = genai.Client(api_key=gemini_key)
    return client


# AI 서버 일시 과부하(503/429) 자동 재시도 및 예비 모델 전환 헬퍼
def call_gemini_safe(contents, config):
    models = ["gemini-3.5-flash-lite", "gemini-2.5-flash"]
    for idx, m_name in enumerate(models):
        for _ in range(2):
            try:
                return client.models.generate_content(
                    model=m_name,
                    contents=contents,
                    config=config,
                )
            except Exception as e:
                err_msg = str(e)
                if any(k in err_msg for k in ["503", "UNAVAILABLE", "429", "RESOURCE_EXHAUSTED"]):
                    time.sleep(1.2)
                    continue
                if idx < len(models) - 1:
                    break
                raise e
    raise RuntimeError("AI 서버 접속량이 일시적으로 많습니다. 3초 후 다시 눌러주세요.")

def parse_pill_reading_text(p_text: str) -> dict:
    """AI 1회 판독 응답에서 각인·외형·분할선·추정약품명·브리핑을 꺼내 정규화한다."""
    def extract_tag(tag_name):
        if f"[{tag_name}]" in p_text:
            return p_text.split(f"[{tag_name}]")[1].split("[")[0].strip().splitlines()[0].strip()
        return ""

    raw_drug = extract_tag("추정약품명")
    raw_f = extract_tag("앞면각인")
    raw_b = extract_tag("뒷면각인")
    raw_c = extract_tag("색상")
    raw_c2 = extract_tag("보조색상")
    raw_s = extract_tag("모양")
    raw_fm = extract_tag("제형")
    raw_ln = extract_tag("분할선")

    sec_marker = "[유력 약품 · 부작용 및 현장표준지침 활용방안]"
    brief = (sec_marker + "\n" + p_text.split(sec_marker)[1].strip()) if sec_marker in p_text else ""

    new_f = "" if raw_f in ["", "없음"] else raw_f.upper()
    new_b = "" if raw_b in ["", "없음"] else raw_b.upper()
    new_c = normalize_visual_condition(raw_c, COLOR_OPTIONS)
    new_c2 = normalize_visual_condition(raw_c2, COLOR_OPTIONS)
    if new_c2 and new_c2 == new_c:
        new_c2 = None
    new_s = normalize_visual_condition(raw_s, SHAPE_OPTIONS)
    new_fm = normalize_visual_condition(raw_fm, FORM_OPTIONS)
    new_ln = normalize_line_value(raw_ln)
    new_drug = simplify_drug_keyword(raw_drug) if raw_drug not in ["", "없음"] else ""
    return {
        "drug": new_drug,
        "front": new_f,
        "back": new_b,
        "color": new_c,
        "color2": new_c2,
        "shape": new_s,
        "form": new_fm,
        "line": new_ln,
        "brief": brief,
    }

def majority_pick(values: list, tie_fallback=None):
    """2~3회 판독값 중 과반(>=2) 값을 고른다. 과반이 없으면 tie_fallback."""
    if not values:
        return tie_fallback
    counts = {}
    for v in values:
        counts[v] = counts.get(v, 0) + 1
    best = max(counts.values())
    if best >= 2:
        for v in values:
            if counts[v] == best:
                return v
    return tie_fallback


def prepare_image(img_file, rotate_deg: int = 0):
    """모바일 대용량 사진(회전 EXIF · 투명 PNG · 잘린 업로드 포함)도 한 번에 안정적으로 전처리한다. (v1.4 보강)"""
    try:
        img_file.seek(0)
    except Exception:
        pass
    # 전송 중 일부가 잘린 사진도 읽을 수 있는 부분까지 이어서 처리
    try:
        from PIL import ImageFile as _ImageFile
        _ImageFile.LOAD_TRUNCATED_IMAGES = True
    except Exception:
        pass
    # iPhone HEIC 등은 pillow-heif 가 설치돼 있으면 추가 지원
    try:
        import pillow_heif as _pillow_heif
        _pillow_heif.register_heif_opener()
    except Exception:
        pass

    max_side = 1280
    try:
        opened = Image.open(img_file)
    except Exception:
        # 파일 포인터가 소모된 경우를 대비해 한 번 더 처음부터 시도
        img_file.seek(0)
        opened = Image.open(img_file)
    # 대용량 JPEG 은 디코딩 전에 DCT 축소(draft)로 메모리·시간을 절약
    try:
        if opened.format == "JPEG":
            opened.draft("RGB", (max_side, max_side))
    except Exception:
        pass
    # EXIF 회전 정보 반영 (손상된 EXIF 면 원본 그대로)
    try:
        image = ImageOps.exif_transpose(opened)
    except Exception:
        image = opened
    # RGBA·팔레트(투명 PNG) 등은 흰 배경으로 합성해 RGB 로 변환
    try:
        if image.mode == "RGB":
            pass
        elif image.mode in ("RGBA", "LA") or (image.mode == "P" and "transparency" in image.info):
            rgba = image.convert("RGBA")
            background = Image.new("RGB", rgba.size, (255, 255, 255))
            background.paste(rgba, mask=rgba.split()[-1])
            image = background
        else:
            image = image.convert("RGB")
    except Exception:
        image = image.convert("RGB")

    deg = rotate_deg % 360
    if deg != 0:
        image = image.rotate(-deg, expand=True)
    if max(image.size) > max_side:
        image.thumbnail((max_side, max_side))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

# ==========================================
# 🔒 개인정보 가림(마스킹) — AI 판단 없이 픽셀 단위로 결정적 적용
# ==========================================
def apply_privacy_mask(image, top_pct: int, mode: str):
    """이미지 상단 띠(band) 영역을 결정적으로 가린 사본을 반환한다.

    - 검정 채우기: 상단 band를 검은색으로 덮는다.
    - 흐림(블러): 상단 band를 축소→확대(픽셀화) 후 가우시안 블러를 적용해 글자를 읽을 수 없게 한다.
    원본 image 객체는 변경하지 않는다. (원본은 저장하지 않음)
    """
    masked = image.copy()
    width, height = masked.size
    if width <= 0 or height <= 0:
        return masked
    pct = max(0, min(50, int(top_pct or 0)))
    band_h = int(round(height * pct / 100.0))
    if band_h <= 0:
        return masked
    band_h = min(height, band_h)

    if mode == PRIVACY_MASK_MODE_BLUR:
        region = masked.crop((0, 0, width, band_h))
        small_w = max(1, width // 40)
        small_h = max(1, band_h // 40)
        pixelated = region.resize((small_w, small_h), Image.BILINEAR).resize((width, band_h), Image.BILINEAR)
        radius = max(10, int(min(width, band_h) * 0.06))
        blurred = pixelated.filter(ImageFilter.GaussianBlur(radius=radius))
        masked.paste(blurred, (0, 0))
    else:
        ImageDraw.Draw(masked).rectangle([0, 0, width, band_h], fill=(0, 0, 0))
    return masked

_PRIVACY_RRN_RE = re.compile(r"(?<!\d)\d{6}[\s\-–—]?[1-4]\d{6}(?!\d)")
_PRIVACY_PHONE_RE = re.compile(r"(?<!\d)01[016789][\s.\-]?\d{3,4}[\s.\-]?\d{4}(?!\d)")

def _find_privacy_patterns(text: str):
    hits = []
    if not text:
        return hits
    if _PRIVACY_RRN_RE.search(text):
        hits.append("주민등록번호 패턴")
    if _PRIVACY_PHONE_RE.search(text):
        hits.append("휴대폰 번호 패턴")
    return hits

@st.cache_data(show_spinner=False, max_entries=24)
def local_privacy_ocr_check(img_bytes: bytes):
    """마스킹된 이미지를 로컬 OCR(pytesseract)로 다시 읽어 개인정보 패턴 잔존 여부를 검사한다.

    반환: (available, hits, reason)
      - available False: pytesseract 모듈 또는 tesseract 실행파일이 없는 환경 (앱은 계속 동작)
      - hits: ['주민등록번호 패턴', '휴대폰 번호 패턴'] 중 감지된 항목
    """
    try:
        import pytesseract
    except Exception:
        return False, [], "pytesseract 미설치"
    try:
        ocr_img = Image.open(io.BytesIO(img_bytes))
        try:
            ocr_text = pytesseract.image_to_string(ocr_img, lang="kor+eng")
        except Exception:
            ocr_text = pytesseract.image_to_string(ocr_img)
    except Exception as e:
        return False, [], f"tesseract 사용 불가({type(e).__name__})"
    return True, _find_privacy_patterns(ocr_text or ""), ""

def detect_pill_mask_overlap(image, top_pct: int) -> bool:
    """상단 가림 밴드(top_pct%)가 알약(전경 덩어리)과 겹치는지 결정적으로 추정한다.

    - AI를 쓰지 않고 픽셀만으로 판단한다. (개인정보 가림과 같은 결정적 방식)
    - 이미지를 96px 이내로 축소 + 약한 가우시안 블러를 적용해 격자선·눈금 글자 같은
      얇은 선/글씨를 없앤 뒤, 테두리 중앙값을 배경색으로 보고 배경과 충분히 다른
      픽셀이 일정 비율 이상인 '알약이 있는 행'이 가림 밴드 안에 드는지 본다.
    - top_pct가 0이면 항상 False.
    """
    pct = max(0, min(50, int(top_pct or 0)))
    if pct <= 0:
        return False
    width, height = image.size
    if width <= 0 or height <= 0:
        return False
    band_h = int(round(height * pct / 100.0))
    if band_h <= 0:
        return False

    scale = 96.0 / float(max(width, height))
    sw = max(16, int(round(width * scale)))
    sh = max(16, int(round(height * scale)))
    try:
        small = image.convert("RGB").resize((sw, sh), Image.BILINEAR)
        small = small.filter(ImageFilter.GaussianBlur(radius=1.0))
    except Exception:
        return False
    px = small.load()

    border = []
    for x in range(sw):
        for y in (0, 1, sh - 2, sh - 1):
            border.append(px[x, y])
    for y in range(sh):
        for x in (0, 1, sw - 2, sw - 1):
            border.append(px[x, y])
    if not border:
        return False
    br = sorted(p[0] for p in border)[len(border) // 2]
    bg = sorted(p[1] for p in border)[len(border) // 2]
    bb = sorted(p[2] for p in border)[len(border) // 2]

    thr_row = max(2, int(sw * 0.04))
    color_dist_threshold = 45.0
    first_fg_row = None
    for y in range(sh):
        cnt = 0
        for x in range(sw):
            r, g, b = px[x, y]
            d2 = (r - br) ** 2 + (g - bg) ** 2 + (b - bb) ** 2
            if d2 > color_dist_threshold ** 2:
                cnt += 1
                if cnt >= thr_row:
                    first_fg_row = y
                    break
        if first_fg_row is not None:
            break
    if first_fg_row is None:
        return False
    fg_y_orig = first_fg_row * height / float(sh)
    return fg_y_orig < band_h

def build_pill_prompt(with_back: bool = False):
    """낱알 1정 판독 프롬프트.

    - 기본(with_back=False): 기존 1장 프롬프트 그대로.
    - with_back=True: 알약 앞면(첫 번째 사진) + 뒤집은 뒷면(두 번째 사진) 2장을 한 번에 판독하도록 지시한다.
    """
    two_photo_block = ""
    front_field_txt = "(사진에서 한쪽 면에 보이는 영어/숫자 각인만 대문자로 적기. 분할선·가운뎃점(·)·하이픈(-)·슬래시(/) 제거. 앞·뒤가 함께 보이면 사진의 왼쪽/위쪽 면 각인을 적고, 없으면 '없음')"
    back_field_txt = "(같은 사진 안에 반대편 면이 함께 보이면 그 면의 각인을 대문자로 적되, 무지(분할선·십자홈·원형 테두리만 있는 면)이거나 글자가 없으면 반드시 '없음'으로 적으세요. 보이지 않는 각인을 만들어내지 마세요.)"
    if with_back:
        two_photo_block = """
                [첨부 사진 2장 — 같은 알약의 앞면·뒷면 동시 판독]
                - 첫 번째 사진은 알약 앞면입니다.
                - 두 번째 사진은 같은 알약을 뒤집은 뒷면입니다. (뒤집었으므로 좌우가 반전되어 보일 수 있습니다.)
                - 두 사진의 좌우 반전·대칭 위치·모양·색상을 고려해 같은 알약 1정의 앞면과 뒷면으로 짝지으세요.
                - 첫 번째 사진에서 [앞면각인]을, 두 번째 사진에서 [뒷면각인]을 읽어 각각 적으세요.
                - 한쪽 사진에서만 각인이 보이면 다른 쪽은 반드시 '없음'으로 적으세요.
        """
        front_field_txt = "(첫 번째 사진(앞면)에서 보이는 영어/숫자 각인만 대문자로 적기. 분할선·가운뎃점(·)·하이픈(-)·슬래시(/) 제거. 없으면 '없음')"
        back_field_txt = "(두 번째 사진(뒷면)에서 보이는 각인을 대문자로 적되, 무지(분할선·십자홈·원형 테두리만 있는 면)이거나 글자가 없으면 반드시 '없음'으로 적으세요. 보이지 않는 각인을 만들어내지 마세요.)"
    return f"""
                당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
                첨부된 알약 사진을 보고 대한민국 식약처(MFDS) 낱알식별 기준 및 「2023년 개정 119구급대원 현장응급처치 표준지침」에 맞춰 출력하세요.
{two_photo_block}
                [분할선 오판독 방지 절대 규칙]
                1. 알약을 반으로 쪼개기 위해 파여 있는 음각 분할선(일자 '-' 또는 십자 '+')은 절대 문자가 아닙니다. 이를 '1', 'I', 'L', 'T', '-', '+', '/' 등의 각인 문자로 읽지 마세요.
                2. 분할선 위아래로 두 줄 각인이 있으면 분할선을 제외하고 위→아래 순서대로 붙여서 적으세요. (예: 위 DW / 아래 LXN → DWLXN)
                3. 보이지 않는 각인은 추측하지 말고 반드시 '없음'으로 적으세요.
                4. 원형 테두리를 따라 둥글게 새겨진 곡선 각인은 12시 방향부터 시계방향으로 읽어 이어서 적으세요. (예: 테두리를 따라 A·M·L·5 → AML5)
                5. 사진에 보이는 면이 실제 앞면인지 뒷면인지 단정하지 마세요. 보이는 문자를 그대로 옮겨 적고, 어느 면인지는 데이터베이스가 판정합니다.
                6. 각인이 없는 무지 연질캡슐은 각인을 '없음'으로 적고, 색·모양·제형만 정확하게 적으세요.
                7. 한 사진에 앞·뒤가 함께 보이면 양면을 모두 확인하되, 한 면이 무지(글자 없음, 분할선·홈만 있음)면 반드시 '없음'으로 적고 절대 각인을 만들어내지 마세요. 없는 각인을 지어내면 오인식으로 이어집니다.
                8. 무지 면 판단 기준: 분할선·십자홈·원형 테두리만 있는 면은 각인이 아닌 것으로 본다.
                9. 규칙 3('보이지 않는 각인은 반드시 없음으로 적기')은 규칙 7보다 우선합니다. 양면이 함께 보여도 한 면에 글자가 없거나 확신이 없으면 반드시 '없음'으로 적으세요. (예: 한쪽 면 각인 75, 반대 면이 십자홈만 있는 무지면 → [앞면각인] 75, [뒷면각인] 없음)

                [추정약품명]
                (각인과 외형으로 추정되는 대표 한국 의약품 핵심명 1개만 적기. 예: 타이레놀, 아스피린, 노바스크. 확실치 않으면 '없음')

                [앞면각인]
                {front_field_txt}

                [뒷면각인]
                {back_field_txt}

                [색상]
                (식약처 16색 중 가장 가까운 1개만 정확히 선택: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명)

                [보조색상]
                (2색 캡슐처럼 색이 2개인 경우 두 번째 색상을 위 16색 중에서 1개 선택, 단색이면 '없음')

                [모양]
                (식약처 모양 중 가장 가까운 1개만 정확히 선택: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타)

                [제형]
                (식약처 제형 중 가장 가까운 1개만 정확히 선택: 정제, 경질, 연질, 기타)

                [분할선]
                (식약처 분할선 중 가장 가까운 1개만 선택: 없음, +형, -형, 기타. 홈이 없다는 것을 확인했을 때만 '없음', 사진에서 홈 유무가 불확실하면 '모름'으로 적으세요.)

                [유력 약품 · 부작용 및 현장표준지침 활용방안]
                - 유력 약품 : (추정 약품명과 성분·효능을 1줄로 간결하게)
                - 부작용 · 독성 : (주요 부작용 및 과다복용 독성 징후를 1줄로 간결하게)
                - 현장 활용방안 : (구급현장 처치·이송 포인트를 1줄로 쓰고, 해당 시 끝에 대괄호로 실제 페이지 표기: [지침: 2023년 개정 현장표준지침 225p/531p 흉통·NTG금기], [지침: 2023년 개정 현장표준지침 259p/529p 급성저혈당], [지침: 2023년 개정 현장표준지침 249p/107p 뇌졸중·항응고출혈], [지침: 2023년 개정 현장표준지침 230p/236p 서맥·실신], [지침: 2023년 개정 현장표준지침 387p 중독])
                """


def build_pouch_prompt(with_back: bool = False):
    """다중 스캔(약포지 · 여러 알) 판독 프롬프트.

    - 기본(with_back=False): 1장 판독 그대로.
    - with_back=True: 약포지 앞면(첫 번째 사진) + 좌우로 뒤집은 뒷면(두 번째 사진) 2장을
      대칭 위치·모양·색상 기준으로 짝지어 각 알약의 front/back을 하나로 묶어 반환하도록 지시한다.
    """
    if not with_back:
        return """
                당신은 119 구급대원을 보조하는 의약품 외형 분리 AI입니다.
                사진 속 약포지 또는 바닥에 흩어진 여러 알약들을 하나씩 분리해 식약처(MFDS) 낱알검색 기준으로 JSON 배열로만 출력하세요.
                음각 분할선(-, +)은 절대 문자(1, I, T 등)로 읽지 마세요.
                원형 테두리를 따라 둥글게 새겨진 곡선 각인은 12시 방향부터 시계방향으로 읽어 이어서 적으세요.
                사진에 보이는 면이 앞면인지 뒷면인지 단정하지 말고 보이는 문자만 그대로 적으세요.
                같은 약이 앞·뒤로 함께 보이면 한 객체의 front와 back에 나누어 적으세요. 다만 한 면이 무지(글자 없음, 분할선·십자홈·원형 테두리만 있음)면 반드시 '' 또는 '없음'으로 적고 절대 각인을 만들어내지 마세요. 보이지 않는 각인은 추측하지 말고 '없음'으로 적으세요. (분할선·십자홈·원형 테두리만 있는 면은 각인이 아닌 것으로 본다.)

                각 객체 형식:
                {
                  "front": "표면에 보이는 영어/숫자 각인 (대문자, 분할선 위아래 두 줄 각인은 위→아래 순서대로 합치고 ·/-/공백 제거. 예: D·W / LXN → DWLXN. 없으면 '')",
                  "back": "반대편 면의 각인. 무지(분할선·십자홈만 있는 면)이거나 없으면 ''", 
                  "color": "식약처 16색 중 1개만: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명",
                  "shape": "식약처 모양 중 1개만: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타",
                  "form": "식약처 제형 중 1개만: 정제, 경질, 연질, 기타",
                  "line": "식약처 분할선 중 1개만: 없음, +형, -형, 기타 (홈 유무가 불확실하면 '모름')",
                  "note": "각인 유무 또는 뒤집힘 여부 등 1줄 현장 메모"
                }
                """
    return """
                당신은 119 구급대원을 보조하는 의약품 외형 분리 AI입니다.
                첨부한 사진 2장은 같은 약포지의 앞면과 뒷면입니다. 사진에 있는 약포지·여러 알을 알약별로 짝지어 판독해 식약처(MFDS) 낱알검색 기준으로 JSON 배열로만 출력하세요.
                음각 분할선(-, +)은 절대 문자(1, I, T 등)로 읽지 마세요.
                원형 테두리를 따라 둥글게 새겨진 곡선 각인은 12시 방향부터 시계방향으로 읽어 이어서 적으세요.

                [첨부 사진 순서]
                - 첫 번째 사진은 약포지 앞면입니다.
                - 두 번째 사진은 약포지를 좌우로 뒤집은 뒷면입니다. (뒤집었으므로 좌우가 반전되어 보입니다.)

                [앞·뒤 짝짓기 규칙 — 반드시 지키세요]
                - 약포지를 좌우로 뒤집었을 때의 대칭 위치와 모양·색상을 기준으로, 첫 번째 사진(앞면)의 알약과 두 번째 사진(뒷면)의 알약을 1:1로 짝지으세요.
                - 좌우로 뒤집으면 위치가 반대가 됩니다. 예: 앞면 사진 왼쪽 위 알약은 뒷면 사진 오른쪽 위 알약과 같은 알약입니다.
                - 각 알약의 front(앞면 각인)와 back(뒷면 각인)을 하나의 항목으로 묶어 반환하세요.
                - 같은 알약을 앞면 사진과 뒷면 사진에서 따로 두 항목으로 중복 나열하지 마세요.
                - 앞면 또는 뒷면에서만 보이는 알약은 보이는 쪽 각인만 적고 note에 적으세요.
                - 한 면이 무지(글자 없음, 분할선·십자홈·원형 테두리만 있음)면 반드시 '' 또는 '없음'으로 적고 절대 각인을 만들어내지 마세요. 보이지 않는 각인은 추측하지 말고 '없음'으로 적으세요. (분할선·십자홈·원형 테두리만 있는 면은 각인이 아닌 것으로 본다.)

                각 객체 형식:
                {
                  "front": "앞면(첫 번째 사진)에서 보이는 영어/숫자 각인 (대문자, 분할선 위아래 두 줄 각인은 위→아래 순서대로 합치고 ·/-/공백 제거. 예: D·W / LXN → DWLXN. 없으면 '')",
                  "back": "뒷면(두 번째 사진)의 각인. 무지(분할선·십자홈만 있는 면)이거나 없으면 ''", 
                  "color": "식약처 16색 중 1개만: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명",
                  "shape": "식약처 모양 중 1개만: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타",
                  "form": "식약처 제형 중 1개만: 정제, 경질, 연질, 기타",
                  "line": "식약처 분할선 중 1개만: 없음, +형, -형, 기타 (홈 유무가 불확실하면 '모름')",
                  "note": "각인 유무 또는 짝짓기 메모 등 1줄 현장 메모"
                }
                """


def build_rx_prompt():
    return """
                당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
                첨부된 처방전 이미지를 판독해 아래 양식대로 현장에서 3초 안에 읽히도록 짧고 명확하게 작성하세요.
                [개인정보 보호 절대 규칙] 환자의 성명, 주민등록번호, 주소, 전화번호 등 개인식별정보는 절대 읽거나 출력하지 마세요.
                이미지가 90도 또는 180도 회전되어 있더라도 글자 방향에 맞춰 인쇄된 모든 약품을 빠짐없이 읽으세요.
                불확실한 글자는 추측하지 말고 '없음'으로 적으세요.

                [판독 불가 · 0건 처리 절대 규칙]
                - 처방전에서 약품을 하나도 읽지 못했거나 약품 목록이 0건이면 [추출약품목록]에는 '판독 불가'라고만 적으세요.
                - 이 경우 '핵심위험요약'을 '특이 위험 없음', '위험 없음', '안전' 등으로 절대 요약하지 말고, '약물을 확인하지 못했습니다. 위험도를 평가할 수 없습니다.'라고 적으세요.
                - 일부 약품만 읽혔거나 읽지 못한 글자가 있으면 읽은 약품 목록과 함께, 판독하지 못한 약품이 더 있을 수 있다고 명시하세요.

                [추출약품목록]
                (처방전에 적힌 모든 약품의 핵심 검색어만 쉼표(,)로 구분해 한 줄로 나열. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg', '4mg', '200mg' 등은 반드시 제거할 것. 예: 아스피린, 플라빅스, 노바스크, 리피토, 글루코파지. 읽지 못했거나 없으면 '판독 불가')

                [처방 약물 전체 목록 및 추정 기저질환]
                - 약품명 : 효능 및 추정 기저질환(질병분류기호)을 1줄로 간결하게

                [약물 부작용 및 2023년 개정 현장표준지침 활용방안]
                - 핵심위험요약 : 부작용 및 구급현장 조치사항을 1줄로 쓰고, 해당 시 끝에 대괄호로 실제 페이지 표기: [지침: 2023년 개정 현장표준지침 225p/531p 흉통·NTG금기], [지침: 2023년 개정 현장표준지침 259p/529p 급성저혈당], [지침: 2023년 개정 현장표준지침 249p/107p 뇌졸중·항응고출혈], [지침: 2023년 개정 현장표준지침 230p/236p 서맥·실신], [지침: 2023년 개정 현장표준지침 387p 중독]
                """


def build_criteria_prompt(cond_list, db_context_str):
    return f"""
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            구급대원이 입력한 식약처 낱알 조건과 식약처 DB 조회 후보를 바탕으로 유력 약품과 부작용, 그리고 「2023년 개정 119구급대원 현장응급처치 표준지침」 기반 현장 활용방안을 간결하게 요약하세요.

            [입력된 낱알 조건]
            {', '.join(cond_list)}

            [식약처 DB 실제 조회 후보]
            {db_context_str}

            아래 양식대로 각 항목을 1줄씩 짧고 명확하게 작성하세요 (DB 조회 후보가 있으면 반드시 그 목록을 최우선 근거로 설명할 것):
            [후보약품명]
            (가장 유력한 한국 의약품 핵심명 1개만 적기. 예: 타이레놀, 아스피린, 노바스크. 특정 불가하면 '없음')

            [유력 약품 · 부작용 및 현장표준지침 활용방안]
            - 유력 약품 : (유력 약품명과 성분·약효군을 1줄로)
            - 부작용 · 독성 : (주요 부작용 및 과다복용 독성 징후를 1줄로)
            - 현장 활용방안 : (구급현장 처치·이송 포인트를 1줄로 쓰고, 해당 시 끝에 대괄호로 실제 페이지 표기: [지침: 2023년 개정 현장표준지침 225p/531p 흉통·NTG금기], [지침: 2023년 개정 현장표준지침 259p/529p 급성저혈당], [지침: 2023년 개정 현장표준지침 249p/107p 뇌졸중·항응고출혈], [지침: 2023년 개정 현장표준지침 230p/236p 서맥·실신], [지침: 2023년 개정 현장표준지침 387p 중독])
            """
