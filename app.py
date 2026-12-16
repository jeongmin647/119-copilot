import os
import gzip
import json
import re
import html
import urllib.parse
import streamlit as st
import streamlit.components.v1 as components
from PIL import Image, ImageOps, ImageEnhance
from google import genai

st.set_page_config(page_title="119 AI 구급 코파일럿", page_icon="🚑", layout="centered")

st.title("🚑 119 AI 구급 코파일럿")
st.caption("식약처 낱알식별 내장 DB(0.01초 고속 조회) · 식약처 표준 외형·각인 및 다중 처방전 판독 시스템")

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "")
if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

client = genai.Client(api_key=gemini_key)

# 옵션 상수 정의 (식약처 의약품안전나라 낱알검색 기준)
COLOR_OPTIONS = [
    "하양", "노랑", "주황", "분홍",
    "빨강", "갈색", "연두", "초록",
    "청록", "파랑", "남색", "자주",
    "보라", "회색", "검정", "투명",
]
SHAPE_OPTIONS = [
    "원형", "타원형", "반원형", "삼각형",
    "사각형", "마름모", "장방형", "오각형",
    "육각형", "팔각형", "기타",
]
FORM_OPTIONS = ["정제", "경질", "연질", "기타"]
LINE_OPTIONS = ["없음", "+형", "-형", "기타"]

# 식약처 DB 성상(CHART) 표기 보조 매핑
COLOR_SYNONYM_MAP = {
    "하양": ["하양", "백색"],
    "노랑": ["노랑", "미황", "담황"],
    "주황": ["주황", "등색"],
    "분홍": ["분홍", "담홍"],
    "빨강": ["빨강", "적색"],
    "갈색": ["갈색", "다갈"],
    "연두": ["연두", "담녹"],
    "초록": ["초록", "녹색"],
    "청록": ["청록"],
    "파랑": ["파랑", "청색"],
    "남색": ["남색", "감청"],
    "자주": ["자주", "자색"],
    "보라": ["보라"],
    "회색": ["회색"],
    "검정": ["검정", "흑색"],
    "투명": ["투명"],
}

# 내장 식약처 낱알 DB 로드 및 고속 검색용 인덱스 생성
@st.cache_resource(show_spinner=False)
def load_local_pill_db():
    base_dir = os.path.dirname(os.path.abspath(__file__))
    db_path = os.path.join(base_dir, "pills_db.json.gz")
    if not os.path.exists(db_path):
        return []

    with gzip.open(db_path, "rt", encoding="utf-8") as f:
        raw_list = json.load(f)

    indexed = []
    for it in raw_list:
        pf = str(it.get("PRINT_FRONT") or "")
        pb = str(it.get("PRINT_BACK") or "")
        name = str(it.get("ITEM_NAME") or "")
        it["_pf_norm"] = re.sub(r"[\s\-|]", "", pf).upper()
        it["_pb_norm"] = re.sub(r"[\s\-|]", "", pb).upper()
        it["_name_norm"] = re.sub(r"\s+", "", name).lower()
        it["_c1"] = str(it.get("COLOR_CLASS1") or "")
        it["_c2"] = str(it.get("COLOR_CLASS2") or "")
        it["_color_all"] = f"{it['_c1']} {it['_c2']} {it.get('CHART') or ''}"
        it["_form_all"] = f"{it.get('FORM_CODE_NAME') or ''} {it.get('CHART') or ''}"
        it["_line_all"] = f"{it.get('LINE_FRONT') or ''} {it.get('LINE_BACK') or ''}"
        indexed.append(it)
    return indexed

PILL_DB = load_local_pill_db()

# 세션 상태 초기화
for key, default in [
    ("last_pill_file_id", ""),
    ("pill_rotate_deg", 0),
    ("last_pouch_file_id", ""),
    ("pouch_rotate_deg", 0),
    ("pouch_pills", []),
    ("pill_analysis", ""),
    ("pill_drug_name", ""),
    ("pill_front", ""),
    ("pill_back", ""),
    ("pill_color", None),
    ("pill_shape", None),
    ("pill_form", None),
    ("pill_line", None),
    ("auto_fill_kpic_from_mfds", False),
    ("last_rx_file_id", ""),
    ("rx_rotate_deg", 0),
    ("rx_analysis", ""),
    ("rx_drug_list", ""),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# 버튼형 단일 선택 UI 헬퍼
def single_chip_selector(label: str, options: list, key: str):
    if hasattr(st, "pills"):
        return st.pills(label, options, selection_mode="single", key=key)
    else:
        idx = options.index(st.session_state[key]) + 1 if st.session_state.get(key) in options else 0
        choice = st.radio(label, ["전체(미선택)"] + options, index=idx, horizontal=True)
        val = None if choice == "전체(미선택)" else choice
        st.session_state[key] = val
        return val

# 촬영 · 업로드 통합 입력 헬퍼 (모바일 OS 카메라 선택창 활성화 + 앱 내 카메라 직접 실행 동시 지원)
def render_image_input(upload_label: str, cam_label: str, key_prefix: str):
    mode_key = f"{key_prefix}_input_mode"
    if mode_key not in st.session_state:
        st.session_state[mode_key] = "📁 카메라 촬영 · 앨범 선택"

    if hasattr(st, "pills"):
        mode = st.pills(
            "입력 방식",
            ["📁 카메라 촬영 · 앨범 선택", "📸 앱 내 카메라 바로 켜기"],
            selection_mode="single",
            key=mode_key,
            label_visibility="collapsed",
        )
    else:
        mode = st.radio(
            "입력 방식",
            ["📁 카메라 촬영 · 앨범 선택", "📸 앱 내 카메라 바로 켜기"],
            horizontal=True,
            key=mode_key,
            label_visibility="collapsed",
        )

    if mode == "📸 앱 내 카메라 바로 켜기":
        return st.camera_input(cam_label, key=f"{key_prefix}_cam")
    # type 제한을 빼야 안드로이드/iOS에서 Browse files 누를 때 [카메라 / 사진 보관함] 선택창이 함께 뜸
    return st.file_uploader(upload_label, key=f"{key_prefix}_up")

# 용량 및 제형 꼬리표 제거 헬퍼
def simplify_drug_keyword(name: str) -> str:
    name = name.split("(")[0].strip()
    name = re.sub(
        r"\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|mg|g|ml|mcg).*$",
        "",
        name,
        flags=re.IGNORECASE,
    ).strip()
    shortened = re.sub(
        r"(프로텍트정|장용정|이알서방정|서방정|구강붕해정|츄어블정|연질캡슐|경질캡슐|정|캡슐|산|액)$",
        "",
        name,
    ).strip()
    return shortened if len(shortened) >= 2 else name

# 각인 텍스트 정규화 헬퍼
def normalize_imprint_inputs(front_raw: str, back_raw: str, selected_line):
    inferred_line = selected_line
    cleaned = []

    for raw in [front_raw, back_raw]:
        val = raw.strip()
        if not val:
            cleaned.append("")
            continue

        if val in ["분할선", "분할선있음", "분할선 있음", "일자분할선", "일자", "-", "-형", "(-)형"]:
            if not inferred_line:
                inferred_line = "분할선있음" if "분할선" in val else "-형"
            cleaned.append("")
        elif val in ["십자분할선", "십자", "+", "+형", "(+)형"]:
            if not inferred_line:
                inferred_line = "+형"
            cleaned.append("")
        elif val in ["없음", "무", "민무늬", "각인없음"]:
            if not inferred_line:
                inferred_line = "없음"
            cleaned.append("")
        else:
            cleaned.append(val.upper())

    return cleaned[0], cleaned[1], inferred_line

# 이미지 전처리
def prepare_image(img_file, rotate_deg: int = 0):
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    deg = rotate_deg % 360
    if deg != 0:
        image = image.rotate(-deg, expand=True)
    image.thumbnail((1280, 1280))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

# 3방향 회전 버튼(좌 90° / 우 90° / 180°) + 재판독 버튼 공통 UI
def render_rotation_controls(deg_key: str, file_id_key: str, prefix: str):
    c_l, c_r, c_180 = st.columns(3)
    with c_l:
        if st.button("↺ 좌 90°", key=f"{prefix}_rot_l", use_container_width=True):
            st.session_state[deg_key] = (st.session_state[deg_key] - 90) % 360
            st.session_state[file_id_key] = ""
            st.rerun()
    with c_r:
        if st.button("↻ 우 90°", key=f"{prefix}_rot_r", use_container_width=True):
            st.session_state[deg_key] = (st.session_state[deg_key] + 90) % 360
            st.session_state[file_id_key] = ""
            st.rerun()
    with c_180:
        if st.button("🔄 180°", key=f"{prefix}_rot_180", use_container_width=True):
            st.session_state[deg_key] = (st.session_state[deg_key] + 180) % 360
            st.session_state[file_id_key] = ""
            st.rerun()

    if st.button("🔁 현재 각도 다시 판독하기", key=f"{prefix}_re_scan", use_container_width=True):
        st.session_state[file_id_key] = ""
        st.rerun()

# 약학정보원 단일 통합검색 버튼 렌더러
def render_kpic_drug_button(query_text: str):
    safe_q = html.escape(query_text, quote=True)
    btn_label = f"💊 약학정보원에서 '{safe_q}' 통합검색 결과 열기" if query_text else "💊 약학정보원 의약품 통합검색 열기"
    components.html(
        f"""
        <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
          <input type="hidden" name="search_word" value="{safe_q}" />
          <button type="submit" style="width: 100%; padding: 11px 16px; background-color: #F0F2F6; color: #1F2937; border: 1px solid #D1D5DB; border-radius: 8px; font-size: 14px; font-weight: 700; cursor: pointer;">
            {btn_label}
          </button>
        </form>
        """,
        height=52,
    )

# 약학정보원 다중 약품 원클릭 버튼 그리드 렌더러
def render_kpic_multi_buttons(drug_list: list):
    if not drug_list:
        render_kpic_drug_button("")
        return

    forms_html = []
    for drug in drug_list:
        safe_q = html.escape(drug, quote=True)
        forms_html.append(
            f"""
            <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
              <input type="hidden" name="search_word" value="{safe_q}" />
              <button type="submit" style="width: 100%; padding: 10px 8px; background-color: #0066CC; color: white; border: none; border-radius: 8px; font-size: 13.5px; font-weight: 700; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;">
                💊 {safe_q} 검색
              </button>
            </form>
            """
        )

    rows = (len(drug_list) + 1) // 2
    grid_height = rows * 48 + 8
    components.html(
        f"""
        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px; font-family: -apple-system, BlinkMacSystemFont, 'Malgun Gothic', sans-serif;">
          {''.join(forms_html)}
        </div>
        """,
        height=grid_height,
    )

# 식약처 낱알 카드 렌더러
def render_mfds_cards(items: list):
    for item in items:
        item_name = item.get("ITEM_NAME") or "-"
        class_name = item.get("CLASS_NAME") or "정보 없음"
        img_url = item.get("ITEM_IMAGE")
        matched_note = item.get("_matched_note", "")

        with st.container(border=True):
            col_img, col_txt = st.columns([1, 2.4])
            with col_img:
                if img_url:
                    try:
                        st.image(img_url, use_container_width=True)
                    except Exception:
                        st.caption("이미지 없음")
                else:
                    st.caption("이미지 없음")
            with col_txt:
                st.markdown(f"**{item_name}**")
                if matched_note:
                    st.caption(f"✅ {matched_note}")
                st.caption(f"약효분류: {class_name}")

                line_info = f"앞({item.get('LINE_FRONT') or '없음'}) / 뒤({item.get('LINE_BACK') or '없음'})"
                c_disp = item.get("COLOR_CLASS1") or "-"
                if item.get("COLOR_CLASS2"):
                    c_disp = f"{c_disp}·{item.get('COLOR_CLASS2')}"
                st.markdown(
                    f"- **각인:** 앞 `[{item.get('PRINT_FRONT') or '-'}]` / 뒤 `[{item.get('PRINT_BACK') or '-'}]`\n"
                    f"- **외형:** {item.get('DRUG_SHAPE') or '-'} · {c_disp} · 분할선 {line_info}"
                )

# 식약처 기준 외형 일치 항목 계산
def calc_mfds_visual_hits(item: dict, color_val, shape_val, form_val, line_val) -> list:
    hits = []
    if color_val:
        synonyms = COLOR_SYNONYM_MAP.get(color_val, [color_val])
        if any(s in item["_c1"] or s in item["_c2"] or s in item["_color_all"] for s in synonyms):
            hits.append(color_val)

    if shape_val:
        item_shape = str(item.get("DRUG_SHAPE") or "")
        if shape_val == "마름모" and item_shape in ["마름모", "마름모형"]:
            hits.append("마름모")
        elif shape_val == item_shape:
            hits.append(shape_val)

    if form_val:
        form_text = item["_form_all"]
        if form_val == "정제" and ("정" in form_text and "캡슐" not in form_text):
            hits.append("정제")
        elif form_val == "경질" and ("경질" in form_text):
            hits.append("경질")
        elif form_val == "연질" and ("연질" in form_text):
            hits.append("연질")
        elif form_val == "기타" and not any(k in form_text for k in ["정", "경질", "연질"]):
            hits.append("기타")

    if line_val:
        lines_combined = item["_line_all"]
        if line_val == "없음" and ("+" not in lines_combined and "-" not in lines_combined):
            hits.append("분할선없음")
        elif line_val == "분할선있음" and ("+" in lines_combined or "-" in lines_combined):
            hits.append("분할선")
        elif line_val == "+형" and ("+" in lines_combined):
            hits.append("+형")
        elif line_val == "-형" and ("-" in lines_combined):
            hits.append("-형")
        elif line_val == "기타" and lines_combined.strip() and "+" not in lines_combined and "-" not in lines_combined:
            hits.append("기타")

    return hits

# [기능 A] 내장 식약처 DB에서 각인(앞/뒤) + 식약처 외형 고속 검색
def search_local_pill_db(front_txt: str, back_txt: str, color_val, shape_val, form_val, line_val):
    if not PILL_DB:
        return [], False

    f_norm = re.sub(r"[\s\-|]", "", front_txt).upper() if front_txt else ""
    b_norm = re.sub(r"[\s\-|]", "", back_txt).upper() if back_txt else ""
    targets = [t for t in [f_norm, b_norm] if t]
    selected_vis_count = sum(1 for x in [color_val, shape_val, form_val, line_val] if x)

    strict_matches = []
    fallback_matches = []

    for item in PILL_DB:
        pf = item["_pf_norm"]
        pb = item["_pb_norm"]
        sides = [s for s in [pf, pb] if s]

        if targets:
            if not all(any(t in s for s in sides) for t in targets):
                continue

            if (f_norm and b_norm and ((f_norm == pf and b_norm == pb) or (f_norm == pb and b_norm == pf))):
                rank = 0
            elif len(targets) == 1 and targets[0] in sides:
                rank = 0
            elif all(any(s.startswith(t) for s in sides) for t in targets):
                rank = 1
            else:
                rank = 2

            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, line_val)
            item_copy = dict(item)
            if hits:
                item_copy["_matched_note"] = f"식약처 조건 일치 ({', '.join(hits)})"

            sort_key = (rank, -len(hits), len(item.get("ITEM_NAME", "")))
            if selected_vis_count > 0 and len(hits) == selected_vis_count:
                strict_matches.append((sort_key, item_copy))
            fallback_matches.append((sort_key, item_copy))
        else:
            if selected_vis_count == 0:
                continue
            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, line_val)
            if len(hits) == selected_vis_count:
                item_copy = dict(item)
                item_copy["_matched_note"] = f"식약처 조건 일치 ({', '.join(hits)})"
                strict_matches.append(((0, -len(hits), len(item.get("ITEM_NAME", ""))), item_copy))

    if strict_matches:
        strict_matches.sort(key=lambda x: x[0])
        return [x[1] for x in strict_matches[:20]], True

    fallback_matches.sort(key=lambda x: x[0])
    return [x[1] for x in fallback_matches[:20]], False

# [기능 B] 내장 식약처 DB에서 약품명 검색
def search_local_drug_by_name(drug_query: str):
    if not PILL_DB or not drug_query:
        return []

    q_full = re.sub(r"\s+", "", drug_query).lower()
    q_short = re.sub(r"\s+", "", simplify_drug_keyword(drug_query)).lower()
    keywords = [q_full] if q_full == q_short else [q_full, q_short]

    matched = []
    for kw in keywords:
        if not kw:
            continue
        for item in PILL_DB:
            nm = item["_name_norm"]
            if kw in nm:
                rank = 0 if nm.startswith(kw) else 1
                matched.append(((rank, len(nm)), item))
        if matched:
            break

    matched.sort(key=lambda x: x[0])
    return [x[1] for x in matched[:4]]

# DB 파일 상태 배너
if not PILL_DB:
    st.warning("⚠️ `pills_db.json.gz` 파일을 찾을 수 없습니다. 깃허브 저장소 최상단에 파일이 업로드되어 있는지 확인해 주세요.")

# ==========================================
# 메인 화면 2개 탭 (1번: 낱알 식별 / 2번: 처방전 스캔)
# ==========================================
tab_pill, tab_rx = st.tabs(["💊 1. 낱알 각인 · 외형 식별", "📄 2. 처방전 스캔"])

# ------------------------------------------
# TAB 1 (메인): 약 낱알 식별
# ------------------------------------------
with tab_pill:
    st.info("💡 **현장 판별 팁:** 정확한 식별을 위해서는 **낱개로 식별문자(앞/뒤)를 아래 2번 칸에 직접 입력**하거나 **1정씩 근접 촬영**하는 것이 가장 정확합니다. 여러 알이 섞인 약포지는 아래 **[약포지 여러 알 분리 스캔]** 보조 기능을 이용하세요.")

    st.subheader("1. 알약 사진 촬영 · 업로드 (단일 근접 / 약포지 분리)")
    scan_target = st.radio(
        "촬영 대상 선택",
        ["💊 낱알 1정 근접 촬영 (권장)", "📦 약포지(여러 알 혼합) 분리 스캔 (보조)"],
        horizontal=True,
        key="pill_scan_target",
    )

    # --------------------------------------
    # 모드 A: 낱알 1정 근접 촬영 (기본)
    # --------------------------------------
    if "낱알 1정" in scan_target:
        pill_file = render_image_input(
            "📸 알약 1정 촬영 또는 앨범 선택 (Browse files 누르면 카메라/앨범 선택 가능)",
            "알약 1정을 카메라로 가까이 촬영하세요",
            "pill",
        )

        if pill_file is None:
            st.session_state["last_pill_file_id"] = ""
            st.session_state["pill_rotate_deg"] = 0
        else:
            try:
                cur_deg = st.session_state["pill_rotate_deg"]
                p_orig, p_proc = prepare_image(pill_file, cur_deg)
            except Exception:
                st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
                st.stop()

            cap_txt = f"스캔된 알약 이미지 (회전: {cur_deg}°)" if cur_deg else "스캔된 알약 이미지"
            st.image(p_orig, caption=cap_txt, width=260)

            cur_pill_id = f"{pill_file.name}_{pill_file.size}_{cur_deg}"
            if cur_pill_id != st.session_state["last_pill_file_id"]:
                pill_prompt = """
                당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
                첨부된 알약 사진을 보고 대한민국 식약처(MFDS) 낱알식별 기준에 맞춰 판독해 출력하세요.
                보이지 않는 각인은 추측하지 말고 반드시 '없음'으로 적으세요.

                [추정약품명]
                (각인과 외형으로 추정되는 대표 한국 의약품 핵심명 1개만 적기. 예: 타이레놀, 아스피린, 노바스크. 확실치 않으면 '없음')

                [앞면각인]
                (알약 표면에 새겨진 영어/숫자 각인만 띄어쓰기 없이 대문자로 적기. 없으면 '없음')

                [뒷면각인]
                (반대편 각인이 함께 보이면 대문자로 적고, 한 면만 보이거나 각인 문자가 없으면 '없음')

                [색상]
                (식약처 16색 중 가장 가까운 1개만 정확히 선택: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명)

                [모양]
                (식약처 모양 중 가장 가까운 1개만 정확히 선택: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타)

                [제형]
                (식약처 제형 중 가장 가까운 1개만 정확히 선택: 정제, 경질, 연질, 기타)

                [분할선]
                (식약처 분할선 중 가장 가까운 1개만 정확히 선택: 없음, +형, -형, 기타)

                [현장브리핑]
                - 판독된 외형·각인 특징 및 추정 약품·구급현장 주의사항 요약
                """
                try:
                    with st.spinner("⚡ 알약 각인 · 식약처 외형 AI 자동 판독 중..."):
                        p_res = client.models.generate_content(
                            model="gemini-3.5-flash-lite",
                            contents=[pill_prompt, p_proc],
                            config={"temperature": 0.1, "max_output_tokens": 350},
                        )
                        p_text = p_res.text

                        def extract_tag(tag_name):
                            if f"[{tag_name}]" in p_text:
                                return p_text.split(f"[{tag_name}]")[1].split("[")[0].strip().splitlines()[0].strip()
                            return ""

                        raw_drug = extract_tag("추정약품명")
                        raw_f = extract_tag("앞면각인")
                        raw_b = extract_tag("뒷면각인")
                        raw_c = extract_tag("색상")
                        raw_s = extract_tag("모양")
                        raw_fm = extract_tag("제형")
                        raw_ln = extract_tag("분할선")
                        brief = p_text.split("[현장브리핑]")[1].strip() if "[현장브리핑]" in p_text else ""

                        st.session_state["last_pill_file_id"] = cur_pill_id
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(raw_drug) if raw_drug not in ["", "없음"] else ""
                        st.session_state["pill_front"] = "" if raw_f in ["", "없음"] else raw_f.upper()
                        st.session_state["pill_back"] = "" if raw_b in ["", "없음"] else raw_b.upper()
                        st.session_state["pill_color"] = raw_c if raw_c in COLOR_OPTIONS else None
                        st.session_state["pill_shape"] = raw_s if raw_s in SHAPE_OPTIONS else None
                        st.session_state["pill_form"] = raw_fm if raw_fm in FORM_OPTIONS else None
                        st.session_state["pill_line"] = raw_ln if raw_ln in LINE_OPTIONS else None
                        st.session_state["pill_analysis"] = brief
                        st.session_state["auto_fill_kpic_from_mfds"] = True
                        st.rerun()
                except Exception as e:
                    st.error(f"알약 자동 판독 오류: {e}")

            render_rotation_controls("pill_rotate_deg", "last_pill_file_id", "pill")

    # --------------------------------------
    # 모드 B: 약포지(여러 알 혼합) 분리 스캔 (보조)
    # --------------------------------------
    else:
        st.caption("⚠️ 비닐 빛 반사나 뒤집힌 알약은 각인이 안 보일 수 있습니다. 각인이 안 보이면 알약을 뒤집거나 2번 칸에 직접 식별문자를 입력해 주세요.")
        pouch_file = render_image_input(
            "📸 약포지(여러 알 혼합) 촬영 또는 앨범 선택",
            "여러 알이 든 약포지를 평평하게 펴서 촬영하세요",
            "pouch",
        )

        if pouch_file is None:
            st.session_state["last_pouch_file_id"] = ""
            st.session_state["pouch_rotate_deg"] = 0
        else:
            try:
                cur_p_deg = st.session_state["pouch_rotate_deg"]
                po_orig, po_proc = prepare_image(pouch_file, cur_p_deg)
            except Exception:
                st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
                st.stop()

            p_cap = f"스캔된 약포지 이미지 (회전: {cur_p_deg}°)" if cur_p_deg else "스캔된 약포지 이미지"
            st.image(po_orig, caption=p_cap, use_container_width=True)

            cur_pouch_id = f"{pouch_file.name}_{pouch_file.size}_{cur_p_deg}"
            if cur_pouch_id != st.session_state["last_pouch_file_id"]:
                pouch_prompt = """
                당신은 119 구급대원을 보조하는 의약품 외형 분리 AI입니다.
                사진 속 약포지(또는 한 화면)에 있는 각각의 알약들을 하나씩 분리해 식약처(MFDS) 낱알검색 기준으로 JSON 배열로만 출력하세요.
                무리하게 약품명을 추측하지 말고, 사진에서 실제로 관찰되는 특징만 정확히 적으세요.

                각 객체 형식:
                {
                  "front": "표면에 보이는 영어/숫자 각인 (대문자, 없으면 빈 문자열 '')",
                  "back": "반대편 각인이 보이면 기재 (없으면 '')",
                  "color": "식약처 16색 중 1개만: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명",
                  "shape": "식약처 모양 중 1개만: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타",
                  "form": "식약처 제형 중 1개만: 정제, 경질, 연질, 기타",
                  "line": "식약처 분할선 중 1개만: 없음, +형, -형, 기타",
                  "note": "각인 유무 또는 뒤집힘 여부 등 1줄 현장 메모"
                }
                """
                try:
                    with st.spinner("⚡ 약포지 내 알약 개별 분리 및 식약처 외형 분석 중..."):
                        po_res = client.models.generate_content(
                            model="gemini-3.5-flash-lite",
                            contents=[pouch_prompt, po_proc],
                            config={
                                "temperature": 0.1,
                                "max_output_tokens": 900,
                                "response_mime_type": "application/json",
                            },
                        )
                        raw_json_str = po_res.text.strip()
                        raw_json_str = re.sub(r"^```json\s*|\s*```$", "", raw_json_str).strip()
                        parsed_list = json.loads(raw_json_str)
                        if isinstance(parsed_list, dict):
                            parsed_list = parsed_list.get("pills", [parsed_list])

                        clean_pills = []
                        for p_item in parsed_list:
                            if not isinstance(p_item, dict):
                                continue
                            f_txt = str(p_item.get("front") or "").strip().upper()
                            b_txt = str(p_item.get("back") or "").strip().upper()
                            if f_txt in ["없음", "NONE", "NULL"]:
                                f_txt = ""
                            if b_txt in ["없음", "NONE", "NULL"]:
                                b_txt = ""
                            c_val = p_item.get("color") if p_item.get("color") in COLOR_OPTIONS else None
                            s_val = p_item.get("shape") if p_item.get("shape") in SHAPE_OPTIONS else None
                            fm_val = p_item.get("form") if p_item.get("form") in FORM_OPTIONS else None
                            ln_val = p_item.get("line") if p_item.get("line") in LINE_OPTIONS else None
                            note_val = str(p_item.get("note") or "").strip()

                            clean_pills.append({
                                "front": f_txt,
                                "back": b_txt,
                                "color": c_val,
                                "shape": s_val,
                                "form": fm_val,
                                "line": ln_val,
                                "note": note_val,
                            })

                        st.session_state["last_pouch_file_id"] = cur_pouch_id
                        st.session_state["pouch_pills"] = clean_pills
                        st.rerun()
                except Exception as e:
                    st.error(f"약포지 분리 분석 오류: {e}")

            render_rotation_controls("pouch_rotate_deg", "last_pouch_file_id", "pouch")

        # 감지된 알약 개별 리스트 출력 및 원클릭 조건 적용
        if st.session_state["pouch_pills"]:
            st.success(f"📦 총 **{len(st.session_state['pouch_pills'])}개**의 알약이 감지되었습니다. 조회할 알약 버튼을 누르세요.")
            for idx, p_obj in enumerate(st.session_state["pouch_pills"], start=1):
                imp_str = f"앞[{p_obj['front'] or '-'}] / 뒤[{p_obj['back'] or '-'}]"
                vis_str = " · ".join([x for x in [p_obj["color"], p_obj["shape"], p_obj["form"], p_obj["line"]] if x])
                with st.container(border=True):
                    c_info, c_btn = st.columns([2.2, 1])
                    with c_info:
                        st.markdown(f"**{idx}번 알약** — 각인 `{imp_str}`")
                        st.caption(f"외형: {vis_str or '미상'} | {p_obj['note']}")
                    with c_btn:
                        if st.button(f"🔍 {idx}번 조건 적용", key=f"apply_pouch_{idx}", use_container_width=True):
                            st.session_state["pill_front"] = p_obj["front"]
                            st.session_state["pill_back"] = p_obj["back"]
                            st.session_state["pill_color"] = p_obj["color"]
                            st.session_state["pill_shape"] = p_obj["shape"]
                            st.session_state["pill_form"] = p_obj["form"]
                            st.session_state["pill_line"] = p_obj["line"]
                            st.session_state["pill_drug_name"] = ""
                            st.session_state["auto_fill_kpic_from_mfds"] = True
                            st.rerun()

    # 2번 섹션: 식별 표시 (앞 · 뒤) 및 식약처 낱알검색 외형 선택
    st.divider()
    st.subheader("2. 식별 표시 (앞 · 뒤) 및 식약처 외형 선택")
    st.caption("※ 식약처 의약품안전나라 낱알검색 표준(모양 11종 · 색상 16종 · 제형 · 분할선)과 내장 DB가 1:1로 연동됩니다.")

    col_f, col_b = st.columns(2)
    with col_f:
        front_raw = st.text_input(
            "앞면 식별문자 (앞)",
            key="pill_front",
            placeholder="예: TYNL, 75, AML 5",
        )
    with col_b:
        back_raw = st.text_input(
            "뒷면 식별문자 (뒤)",
            key="pill_back",
            placeholder="예: 500, 1171 (없으면 비움)",
        )

    sel_shape = single_chip_selector("모양선택", SHAPE_OPTIONS, "pill_shape")
    sel_color = single_chip_selector("색상선택 (식약처 16색 기준)", COLOR_OPTIONS, "pill_color")

    col_fm, col_ln = st.columns(2)
    with col_fm:
        sel_form = single_chip_selector("제형선택", FORM_OPTIONS, "pill_form")
    with col_ln:
        sel_line = single_chip_selector("분할선", LINE_OPTIONS, "pill_line")

    front_clean, back_clean, effective_line = normalize_imprint_inputs(front_raw, back_raw, sel_line)

    has_any_input = any([front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line])
    pill_items, is_strict_match = search_local_pill_db(
        front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line
    ) if has_any_input else ([], False)

    if st.session_state["auto_fill_kpic_from_mfds"]:
        st.session_state["auto_fill_kpic_from_mfds"] = False
        if not st.session_state["pill_drug_name"] and pill_items:
            st.session_state["pill_drug_name"] = simplify_drug_keyword(pill_items[0].get("ITEM_NAME", ""))

    col_run, col_reset = st.columns([2.2, 1])
    with col_run:
        run_criteria_ai = st.button("🔍 입력·체크된 조건으로 AI 후보 약품 판별", type="primary", use_container_width=True)
    with col_reset:
        reset_all = st.button("🔄 초기화", use_container_width=True)

    if reset_all:
        st.session_state["last_pill_file_id"] = ""
        st.session_state["pill_rotate_deg"] = 0
        st.session_state["last_pouch_file_id"] = ""
        st.session_state["pouch_rotate_deg"] = 0
        st.session_state["pouch_pills"] = []
        st.session_state["pill_analysis"] = ""
        st.session_state["pill_drug_name"] = ""
        st.session_state["pill_front"] = ""
        st.session_state["pill_back"] = ""
        st.session_state["pill_color"] = None
        st.session_state["pill_shape"] = None
        st.session_state["pill_form"] = None
        st.session_state["pill_line"] = None
        st.rerun()

    if run_criteria_ai:
        if has_any_input:
            cond_list = []
            if front_clean:
                cond_list.append(f"앞면각인:{front_clean}")
            if back_clean:
                cond_list.append(f"뒷면각인:{back_clean}")
            if sel_shape:
                cond_list.append(f"모양:{sel_shape}")
            if sel_color:
                cond_list.append(f"색상:{sel_color}")
            if sel_form:
                cond_list.append(f"제형:{sel_form}")
            if effective_line:
                cond_list.append(f"분할선:{effective_line}")

            db_context_lines = []
            for it in pill_items[:10]:
                db_context_lines.append(
                    f"- {it.get('ITEM_NAME')} | 각인: 앞[{it.get('PRINT_FRONT') or '-'}] 뒤[{it.get('PRINT_BACK') or '-'}] | 외형: {it.get('DRUG_SHAPE')}/{it.get('COLOR_CLASS1')} | 분류: {it.get('CLASS_NAME') or '-'}"
                )
            db_context_str = "\n".join(db_context_lines) if db_context_lines else "DB 직접 매칭 결과 없음"

            criteria_prompt = f"""
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            구급대원이 입력한 식약처 낱알 조건과 식약처 DB 조회 후보를 바탕으로 유력 약품과 현장 주의사항을 요약하세요.

            [입력된 낱알 조건]
            {', '.join(cond_list)}

            [식약처 DB 실제 조회 후보]
            {db_context_str}

            아래 양식대로 간결하게 작성하세요 (DB 조회 후보가 있으면 반드시 그 목록을 최우선 근거로 설명할 것):
            [후보약품명]
            (가장 유력한 한국 의약품 핵심명 1개만 적기. 예: 타이레놀, 아스피린, 노바스크. 특정 불가하면 '없음')

            [유력 후보 약품 및 주의사항]
            - 해당 각인·외형에 해당하는 국내 유통 의약품명, 성분·약효군, 119 구급현장 주의사항 요약
            """
            try:
                with st.spinner("⚡ 식약처 DB 대조 및 AI 후보 약품 분석 중..."):
                    c_res = client.models.generate_content(
                        model="gemini-3.5-flash-lite",
                        contents=[criteria_prompt],
                        config={"temperature": 0.1, "max_output_tokens": 400},
                    )
                    c_text = c_res.text
                    raw_cand = ""
                    if "[후보약품명]" in c_text:
                        raw_cand = c_text.split("[후보약품명]")[1].split("[")[0].strip().splitlines()[0].strip()
                    brief_cand = c_text.split("[유력 후보 약품 및 주의사항]")[1].strip() if "[유력 후보 약품 및 주의사항]" in c_text else c_text

                    if raw_cand and raw_cand != "없음":
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(raw_cand)
                    elif pill_items:
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(pill_items[0].get("ITEM_NAME", ""))
                    st.session_state["pill_analysis"] = brief_cand
                    st.rerun()
            except Exception as e:
                st.error(f"후보 약품 판별 오류: {e}")
        else:
            st.warning("앞·뒤 각인이나 모양·색상·제형·분할선 중 하나 이상을 먼저 입력/선택해 주세요.")

    if st.session_state["pill_analysis"]:
        st.info(st.session_state["pill_analysis"])

    # [별도 섹션 1] 식약처 (MFDS) 낱알식별 DB 결과
    st.divider()
    st.subheader(f"3. 🏛️ 식약처 (MFDS) 낱알식별 DB 조회 결과 (총 {len(PILL_DB):,}건 내장)")

    if has_any_input:
        active_conds = []
        if front_clean:
            active_conds.append(f"앞[{front_clean}]")
        if back_clean:
            active_conds.append(f"뒤[{back_clean}]")
        if sel_shape:
            active_conds.append(f"모양:{sel_shape}")
        if sel_color:
            active_conds.append(f"색상:{sel_color}")
        if sel_form:
            active_conds.append(f"제형:{sel_form}")
        if effective_line:
            active_conds.append(f"분할선:{effective_line}")
        st.caption("🔎 적용된 식약처 검색 조건: " + " · ".join(active_conds))

        if pill_items:
            if is_strict_match:
                st.success(f"선택한 식약처 조건과 정확히 일치하는 의약품 {len(pill_items)}건 매칭됨")
            else:
                st.info(f"각인 일치 의약품 {len(pill_items)}건 조회됨 (외형 표기 일부 상이 품목 포함)")
            render_mfds_cards(pill_items)
        else:
            st.warning("식약처 DB에서 일치하는 항목을 찾지 못했습니다.")
    else:
        st.caption("2번에서 각인(앞·뒤) 또는 식약처 외형 버튼을 선택하면 식약처 등록 약품 사진과 정보가 즉시 표시됩니다.")

    # [별도 섹션 2] 식약처 원문 낱알검색 & 약학정보원 보조 조회
    st.divider()
    st.subheader("4. 🔗 식약처 낱알검색 원문 · 약학정보원 보조 조회")

    mfds_checklist = []
    if front_clean:
        mfds_checklist.append(f"앞: **{front_clean}**")
    if back_clean:
        mfds_checklist.append(f"뒤: **{back_clean}**")
    if sel_shape:
        mfds_checklist.append(f"모양: **{sel_shape}**")
    if sel_color:
        mfds_checklist.append(f"색상: **{sel_color}**")
    if sel_form:
        mfds_checklist.append(f"제형: **{sel_form}**")
    if sel_line:
        mfds_checklist.append(f"분할선: **{sel_line}**")

    if mfds_checklist:
        st.info("📋 식약처 낱알검색 대조용 체크 요약: " + " ｜ ".join(mfds_checklist))

    st.link_button(
        "🏛️ 식약처 의약품안전나라 낱알검색 페이지 바로 열기 (도안·장축/단축 상세검색용)",
        "https://nedrug.mfds.go.kr/searchDrug",
        use_container_width=True,
    )

    if front_clean or back_clean:
        c1, c2 = st.columns(2)
        with c1:
            st.caption("앞 복사")
            st.code(front_clean if front_clean else "-", language="text")
        with c2:
            st.caption("뒤 복사")
            st.code(back_clean if back_clean else "-", language="text")

    pill_kw = st.text_input(
        "후보 약품명으로 약학정보원(KPIC) 상세정보 열기",
        key="pill_drug_name",
        placeholder="예: 타이레놀, 아스피린, 노바스크",
    ).strip()

    if pill_kw:
        render_kpic_drug_button(pill_kw)

# ------------------------------------------
# TAB 2: 처방전 촬영 (다중 약품 동시 추출 및 검색)
# ------------------------------------------
with tab_rx:
    st.subheader("1. 처방전 촬영 · 업로드 (다중 약품 자동 인식)")
    rx_file = render_image_input(
        "📸 처방전 촬영 또는 앨범 선택 (Browse files 누르면 카메라/앨범 선택 가능)",
        "처방전을 카메라로 촬영하세요",
        "rx",
    )

    if rx_file is None:
        st.session_state["last_rx_file_id"] = ""
        st.session_state["rx_rotate_deg"] = 0
    else:
        try:
            cur_rx_deg = st.session_state["rx_rotate_deg"]
            rx_orig, rx_proc = prepare_image(rx_file, cur_rx_deg)
        except Exception:
            st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
            st.stop()

        rx_cap = f"스캔된 처방전 (회전: {cur_rx_deg}°)" if cur_rx_deg else "스캔된 처방전"
        st.image(rx_orig, caption=rx_cap, use_container_width=True)

        cur_rx_id = f"{rx_file.name}_{rx_file.size}_{cur_rx_deg}"
        if cur_rx_id != st.session_state["last_rx_file_id"]:
            rx_prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 처방전 이미지를 판독해 아래 양식대로 핵심만 짧게 작성하세요.
            이미지가 90도 또는 180도 회전되어 있더라도 글자 방향에 맞춰 인쇄된 모든 약품을 빠짐없이 읽으세요.
            불확실한 글자는 추측하지 말고 '없음'으로 적으세요.

            [추출약품목록]
            (처방전에 적힌 모든 약품의 핵심 검색어만 쉼표(,)로 구분해 한 줄로 나열. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg', '4mg', '200mg' 등은 반드시 제거할 것. 예: 아스피린, 플라빅스, 노바스크, 리피토, 글루코파지)

            [처방 약물 전체 목록 및 추정 기저질환]
            - 식별된 모든 약품명(용량·효능 포함)과 추정 기저질환(질병분류기호 포함) 요약

            [구급현장 핵심 주의사항 (레드플래그)]
            - 항응고제/항혈소판제(출혈 경향), 혈압/당뇨약(저혈압·저혈당), 스테로이드 장기복용, 니트로글리세린 금기약(PDE5 억제제 등) 최우선 경고

            [수용문의 · 의료지도용 1줄 요약]
            - 병원 인계 시 바로 읽을 수 있는 한 줄 브리핑
            """
            try:
                with st.spinner("⚡ 처방전 내 모든 약품 AI 자동 판독 중..."):
                    res = client.models.generate_content(
                        model="gemini-3.5-flash-lite",
                        contents=[rx_prompt, rx_proc],
                        config={"temperature": 0.1, "max_output_tokens": 800},
                    )
                    full_text = res.text
                    st.session_state["rx_analysis"] = full_text
                    st.session_state["last_rx_file_id"] = cur_rx_id

                    raw_list_line = ""
                    if "[추출약품목록]" in full_text:
                        part = full_text.split("[추출약품목록]")[1].split("[")[0].strip()
                        raw_list_line = part.splitlines()[0].strip().lstrip("- ").strip()

                    if raw_list_line and raw_list_line != "없음":
                        parsed_drugs = []
                        for item_raw in raw_list_line.split(","):
                            cleaned_item = simplify_drug_keyword(item_raw.strip())
                            if cleaned_item and cleaned_item not in parsed_drugs:
                                parsed_drugs.append(cleaned_item)
                        st.session_state["rx_drug_list"] = ", ".join(parsed_drugs)
                    else:
                        st.session_state["rx_drug_list"] = ""
                    st.rerun()
            except Exception as e:
                st.error(f"처방전 자동 분석 오류: {e}")

        render_rotation_controls("rx_rotate_deg", "last_rx_file_id", "rx")

    if st.session_state["rx_analysis"]:
        st.divider()
        st.subheader("AI 현장 브리핑")
        st.markdown(st.session_state["rx_analysis"])

    # 추출된 다중 약품 리스트 파싱
    st.divider()
    st.subheader("2. 🏛️ 식약처 (MFDS) 다중 약품 DB 동시 조회")
    rx_raw_input = st.text_input(
        "인식된 약품 목록 (쉼표 ',' 로 구분하여 여러 약 동시 검색 / 직접 수정 가능)",
        key="rx_drug_list",
        placeholder="예: 아스피린, 플라빅스, 노바스크, 리피토, 글루코파지",
    ).strip()

    rx_drugs = []
    if rx_raw_input:
        for d_part in rx_raw_input.split(","):
            d_clean = d_part.strip()
            if d_clean and d_clean not in rx_drugs:
                rx_drugs.append(d_clean)

    if rx_drugs:
        st.caption(f"🔎 총 **{len(rx_drugs)}개** 약품 동시 조회 결과: {', '.join(rx_drugs)}")
        for idx, drug_kw in enumerate(rx_drugs, start=1):
            items = search_local_drug_by_name(drug_kw)
            header_badge = f"✅ {len(items)}건 매칭" if items else "⚠️ 미매칭"
            with st.expander(f"{idx}. {drug_kw} ({header_badge})", expanded=True):
                if items:
                    render_mfds_cards(items)
                else:
                    st.caption(f"식약처 낱알 DB에서 '{drug_kw}' 일치 항목이 없습니다. 아래 약학정보원 버튼을 이용해 주세요.")
    else:
        st.caption("처방전을 촬영하거나 약품명을 쉼표(,)로 구분해 입력하면 모든 약품의 식약처 정보가 동시에 표시됩니다.")

    # [별도 섹션] 약학정보원 (KPIC) 개별 원클릭 조회
    st.divider()
    st.subheader("3. 💊 약학정보원 (KPIC) 약품별 원클릭 조회")
    if rx_drugs:
        st.caption("각 약품 버튼을 누르면 약학정보원 상세 검색 결과가 새 창으로 바로 열립니다.")
        render_kpic_multi_buttons(rx_drugs)
    else:
        render_kpic_drug_button("")

    if rx_drugs:
        with st.expander("🔗 식약처 의약품안전나라 약품별 원문 링크"):
            for d_kw in rx_drugs:
                encoded_rx = urllib.parse.quote(d_kw)
                st.link_button(
                    f"🔗 식약처 의약품안전나라에서 '{d_kw}' 열기",
                    f"https://nedrug.mfds.go.kr/searchDrug?itemName={encoded_rx}",
                    use_container_width=True,
                )
