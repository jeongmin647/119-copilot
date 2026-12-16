import streamlit as st
import streamlit.components.v1 as components
import requests
import urllib.parse
import re
import html
from PIL import Image, ImageOps, ImageEnhance
from google import genai

st.set_page_config(page_title="119 AI 구급 코파일럿", page_icon="🚑", layout="centered")

st.title("🚑 119 AI 구급 코파일럿")
st.caption("식약처 낱알식별 DB 연동 · 각인(앞/뒤) 우선 식별 및 처방전 비전 판독 시스템")

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "").strip().strip('"').strip("'")
data_key = st.secrets.get("DATA_GO_KR_KEY", "").strip().strip('"').strip("'")

if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

if not data_key:
    st.warning("DATA_GO_KR_KEY가 설정되지 않았습니다. Streamlit Secrets에 공공데이터 인증키를 입력해 주세요.")

client = genai.Client(api_key=gemini_key)

# 공공데이터포털 WAF 차단 우회용 브라우저 헤더
BROWSER_HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
    "Accept": "application/json, text/xml, */*",
}

# 옵션 상수 정의 (약학정보원 기준)
COLOR_OPTIONS = ["하양", "빨강 계열", "초록 계열", "파랑 계열", "보라 계열", "회색", "검정", "투명"]
SHAPE_OPTIONS = ["원형", "타원형", "장방형", "삼각형", "사각형", "마름모형", "오각형", "육각형", "팔각형", "기타"]
FORM_OPTIONS = ["정제", "경질캡슐", "연질캡슐", "기타"]
LINE_OPTIONS = ["없음", "(+)형", "(-)형", "기타"]

COLOR_GROUP_MAP = {
    "하양": ["하양", "백색"],
    "빨강 계열": ["빨강", "노랑", "주황", "분홍", "갈색", "미황", "담황"],
    "초록 계열": ["초록", "연두", "청록"],
    "파랑 계열": ["파랑", "남색"],
    "보라 계열": ["보라", "자주"],
    "회색": ["회색"],
    "검정": ["검정"],
    "투명": ["투명"],
}

# 세션 상태 초기화
for key, default in [
    ("last_pill_file_id", ""),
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
    ("rx_analysis", ""),
    ("rx_drug_name", ""),
    ("mfds_cache", {}),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# 버튼형 단일 선택 UI 헬퍼
def single_chip_selector(label: str, options: list, key: str):
    if hasattr(st, "pills"):
        return st.pills(label, options, selection_mode="single", key=key)
    else:
        idx = options.index(st.session_state[key]) + 1 if st.session_state.get(key) in options else 0
        choice = st.radio(label, ["선택안함"] + options, index=idx, horizontal=True)
        val = None if choice == "선택안함" else choice
        st.session_state[key] = val
        return val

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

        if val in ["분할선", "분할선있음", "분할선 있음", "일자분할선", "일자", "-"]:
            if not inferred_line:
                inferred_line = "분할선있음" if "분할선" in val else "(-)형"
            cleaned.append("")
        elif val in ["십자분할선", "십자", "+"]:
            if not inferred_line:
                inferred_line = "(+)형"
            cleaned.append("")
        elif val in ["없음", "무", "민무늬", "각인없음"]:
            if not inferred_line:
                inferred_line = "없음"
            cleaned.append("")
        else:
            cleaned.append(val.upper())

    return cleaned[0], cleaned[1], inferred_line

# 이미지 전처리
def prepare_image(img_file):
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    image.thumbnail((1280, 1280))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

# 약학정보원 통합검색 원클릭 버튼 렌더러
def render_kpic_drug_button(query_text: str):
    safe_q = html.escape(query_text, quote=True)
    btn_label = f"💊 약학정보원에서 '{safe_q}' 통합검색 결과 열기" if query_text else "💊 약학정보원 의약품 통합검색 열기"
    components.html(
        f"""
        <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
          <input type="hidden" name="search_word" value="{safe_q}" />
          <button type="submit" style="width: 100%; padding: 12px 16px; background-color: #0066CC; color: white; border: none; border-radius: 8px; font-size: 15px; font-weight: 700; cursor: pointer;">
            {btn_label}
          </button>
        </form>
        """,
        height=54,
    )

# 식약처 API 응답 파싱 헬퍼
def parse_mfds_response(res: requests.Response):
    raw_text = res.text.strip()
    try:
        res_json = res.json()
    except Exception:
        auth_m = re.search(r"<returnAuthMsg>(.*?)</returnAuthMsg>", raw_text)
        err_m = re.search(r"<errMsg>(.*?)</errMsg>", raw_text)
        code_m = re.search(r"<returnReasonCode>(.*?)</returnReasonCode>", raw_text)
        msg = auth_m.group(1) if auth_m else (err_m.group(1) if err_m else raw_text[:150])
        code = f" (코드 {code_m.group(1)})" if code_m else ""
        return [], 0, f"HTTP {res.status_code}: {msg}{code}"

    if "OpenAPI_ServiceResponse" in res_json:
        cmm = res_json["OpenAPI_ServiceResponse"].get("cmmMsgHeader", {})
        auth_msg = cmm.get("returnAuthMsg") or cmm.get("errMsg") or "게이트웨이 오류"
        reason_code = cmm.get("returnReasonCode", "")
        return [], 0, f"{auth_msg} (코드 {reason_code})"

    root = res_json.get("response", res_json)
    header = root.get("header", {})
    result_code = str(header.get("resultCode", ""))
    if result_code != "00":
        result_msg = header.get("resultMsg") or str(res_json)[:150]
        return [], 0, f"{result_msg} (코드 {result_code})"

    body = root.get("body", {})
    raw_items = body.get("items", [])
    if isinstance(raw_items, dict):
        items = raw_items.get("item", [raw_items])
        if isinstance(items, dict):
            items = [items]
    elif isinstance(raw_items, list):
        items = raw_items
    else:
        items = []
    return items, int(body.get("totalCount", len(items))), ""

# 식약처 낱알 카드 렌더러
def render_mfds_cards(items: list):
    for item in items:
        item_name = item.get("ITEM_NAME") or item.get("itemName") or "-"
        class_name = item.get("CLASS_NAME") or item.get("entpName") or "정보 없음"
        img_url = item.get("ITEM_IMAGE") or item.get("itemImage")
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

                if "PRINT_FRONT" in item or "DRUG_SHAPE" in item:
                    line_info = f"앞({item.get('LINE_FRONT') or '없음'}) / 뒤({item.get('LINE_BACK') or '없음'})"
                    st.markdown(
                        f"- **각인:** 앞 `[{item.get('PRINT_FRONT') or '-'}]` / 뒤 `[{item.get('PRINT_BACK') or '-'}]`\n"
                        f"- **외형:** {item.get('DRUG_SHAPE') or '-'} · {item.get('COLOR_CLASS1') or '-'} · 분할선 {line_info}"
                    )
                elif item.get("efcyQesitm"):
                    efcy = re.sub(r"<[^>]+>", "", str(item.get("efcyQesitm", ""))).strip()
                    st.markdown(f"- **효능:** {efcy[:90]}...")

# 각인 일치도 + 외형 조건 우선순위 정렬
def score_and_sort_pills(items: list, front_txt: str, back_txt: str, color_grp, shape, form, line) -> list:
    targets = [re.sub(r"[\s\-|]", "", t).upper() for t in [front_txt, back_txt] if t]

    scored_list = []
    for item in items:
        pf_clean = re.sub(r"[\s\-|]", "", str(item.get("PRINT_FRONT") or "")).upper()
        pb_clean = re.sub(r"[\s\-|]", "", str(item.get("PRINT_BACK") or "")).upper()
        sides = [s for s in [pf_clean, pb_clean] if s]

        if not targets:
            imprint_rank = 0
        elif all(t in sides for t in targets):
            imprint_rank = 0
        elif any(s.startswith(t) for t in targets for s in sides):
            imprint_rank = 1
        elif any(t in s for t in targets for s in sides):
            imprint_rank = 2
        else:
            imprint_rank = 3

        visual_hits = []
        if color_grp:
            allowed_colors = COLOR_GROUP_MAP.get(color_grp, [color_grp])
            c_text = f"{item.get('COLOR_CLASS1') or ''} {item.get('COLOR_CLASS2') or ''} {item.get('CHART') or ''}"
            if any(c in c_text for c in allowed_colors):
                visual_hits.append(color_grp)

        if shape:
            item_shape = str(item.get("DRUG_SHAPE") or "")
            if shape == item_shape or (shape in ["타원형", "장방형"] and item_shape in ["타원형", "장방형"]):
                visual_hits.append(item_shape or shape)

        if form:
            form_text = f"{item.get('FORM_CODE_NAME') or ''} {item.get('CHART') or ''}"
            if form == "정제" and ("캡슐" not in form_text):
                visual_hits.append("정제")
            elif form == "경질캡슐" and ("경질" in form_text or "캡슐" in form_text):
                visual_hits.append("경질캡슐")
            elif form == "연질캡슐" and ("연질" in form_text or "캡슐" in form_text):
                visual_hits.append("연질캡슐")

        if line:
            lf = str(item.get("LINE_FRONT") or "").strip()
            lb = str(item.get("LINE_BACK") or "").strip()
            lines_combined = f"{lf} {lb}"
            if line == "없음" and ("+" not in lines_combined and "-" not in lines_combined):
                visual_hits.append("분할선없음")
            elif line == "분할선있음" and ("+" in lines_combined or "-" in lines_combined):
                visual_hits.append("분할선")
            elif line == "(+)형" and ("+" in lines_combined):
                visual_hits.append("(+)형")
            elif line == "(-)형" and ("-" in lines_combined):
                visual_hits.append("(-)형")

        item_copy = dict(item)
        if visual_hits:
            item_copy["_matched_note"] = f"선택 조건 일치 ({', '.join(visual_hits)})"
        scored_list.append(((imprint_rank, -len(visual_hits)), item_copy))

    scored_list.sort(key=lambda x: x[0])
    return [x[1] for x in scored_list]

# [기능 A] 낱알 각인(앞/뒤) 기반 식약처 낱알식별정보 실시간 조회
def search_mfds_pill_safe(api_key: str, front_txt: str, back_txt: str, color_grp, shape, form, line):
    cache_key = f"pill|{front_txt}|{back_txt}|{color_grp}|{shape}|{form}|{line}"
    if cache_key in st.session_state["mfds_cache"]:
        return st.session_state["mfds_cache"][cache_key], ""

    clean_key = urllib.parse.unquote(api_key.strip())
    endpoints = [
        "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService03/getMdcinGrnIdntfcInfoList03",
        "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService02/getMdcinGrnIdntfcInfoList02",
        "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService01/getMdcinGrnIdntfcInfoList01",
    ]
    search_plans = []

    if front_txt and back_txt:
        search_plans.append({"print_front": front_txt, "print_back": back_txt})
        search_plans.append({"print_front": back_txt, "print_back": front_txt})
        search_plans.append({"print_front": front_txt})
        search_plans.append({"print_back": back_txt})
    elif front_txt:
        search_plans.append({"print_front": front_txt})
        search_plans.append({"print_back": front_txt})
    elif back_txt:
        search_plans.append({"print_back": back_txt})
        search_plans.append({"print_front": back_txt})
    else:
        base_plan = {}
        if shape and shape != "기타":
            base_plan["drug_shape"] = shape
        if color_grp:
            for c_name in COLOR_GROUP_MAP.get(color_grp, [])[:2]:
                search_plans.append({**base_plan, "color_class1": c_name})
        elif base_plan:
            search_plans.append(base_plan)

    if not search_plans:
        return [], ""

    collected = []
    seen_seqs = set()
    last_err = ""

    for url in endpoints:
        for plan in search_plans:
            try:
                params = {
                    "serviceKey": clean_key,
                    "type": "json",
                    "numOfRows": 100,
                    "pageNo": 1,
                    **plan,
                }
                res = requests.get(url, params=params, headers=BROWSER_HEADERS, timeout=8.0)
                items, _, err_msg = parse_mfds_response(res)
                if err_msg:
                    last_err = err_msg
                for it in items:
                    seq = it.get("ITEM_SEQ") or it.get("ITEM_NAME")
                    if seq not in seen_seqs:
                        seen_seqs.add(seq)
                        collected.append(it)
            except requests.exceptions.Timeout:
                last_err = "공공데이터포털 서버 응답 시간 초과 (해외 서버 IP 차단 또는 서버 지연)"
                break
            except requests.exceptions.ConnectionError:
                last_err = "공공데이터포털 연결 거부 (Streamlit 해외 IP 방화벽 차단 가능성 높음)"
                break
            except Exception as e:
                last_err = f"요청 예외: {type(e).__name__} - {e}"
                continue
        if collected or "해외" in last_err:
            break

    if not collected:
        return [], last_err

    sorted_items = score_and_sort_pills(collected, front_txt, back_txt, color_grp, shape, form, line)[:15]
    st.session_state["mfds_cache"][cache_key] = sorted_items
    return sorted_items, ""

# [기능 B] 처방전 약품명 기반 식약처 낱알식별정보 실시간 조회
def search_mfds_by_name(api_key: str, drug_query: str):
    cache_key = f"name|{drug_query}"
    if cache_key in st.session_state["mfds_cache"]:
        return st.session_state["mfds_cache"][cache_key]

    clean_key = urllib.parse.unquote(api_key.strip())
    endpoints = [
        ("http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService03/getMdcinGrnIdntfcInfoList03", "item_name"),
        ("http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService02/getMdcinGrnIdntfcInfoList02", "item_name"),
        ("http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService01/getMdcinGrnIdntfcInfoList01", "item_name"),
        ("http://apis.data.go.kr/1471000/DrbEasyDrugInfoService/getDrbEasyDrugInfoList", "itemName"),
    ]
    candidates = [drug_query]
    short_kw = simplify_drug_keyword(drug_query)
    if short_kw != drug_query:
        candidates.append(short_kw)

    last_err = ""
    for url, param_key in endpoints:
        for kw in candidates:
            try:
                params = {
                    "serviceKey": clean_key,
                    "type": "json",
                    "numOfRows": 10,
                    "pageNo": 1,
                    param_key: kw,
                }
                res = requests.get(url, params=params, headers=BROWSER_HEADERS, timeout=8.0)
                items, total, err_msg = parse_mfds_response(res)
                if err_msg:
                    last_err = err_msg
                if items:
                    result_tuple = (items, total, kw, "")
                    st.session_state["mfds_cache"][cache_key] = result_tuple
                    return result_tuple
            except requests.exceptions.Timeout:
                last_err = "공공데이터포털 서버 응답 시간 초과 (해외 서버 IP 차단 또는 서버 지연)"
                break
            except requests.exceptions.ConnectionError:
                last_err = "공공데이터포털 연결 거부 (Streamlit 해외 IP 방화벽 차단 가능성 높음)"
                break
            except Exception as e:
                last_err = f"요청 예외: {type(e).__name__} - {e}"
                continue
        if "해외" in last_err:
            break
    return [], 0, drug_query, last_err

# ==========================================
# 메인 화면 2개 탭 (1번: 낱알 식별 / 2번: 처방전 스캔)
# ==========================================
tab_pill, tab_rx = st.tabs(["💊 1. 낱알 각인 · 외형 식별", "📄 2. 처방전 · 약봉투 스캔"])

# ------------------------------------------
# TAB 1 (메인): 약 낱알 식별
# ------------------------------------------
with tab_pill:
    st.subheader("1. 알약 사진 촬영 (자동 각인·외형 입력)")
    pill_mode = st.radio(
        "촬영 방식",
        ["📁 알약 사진 업로드 (갤러리/PC)", "📸 알약 카메라 촬영 (모바일)"],
        horizontal=True,
        label_visibility="collapsed",
        key="pill_mode_radio",
    )

    pill_file = None
    if "카메라" in pill_mode:
        pill_file = st.camera_input("알약을 가까이 찍으면 아래 2번 항목이 자동 채워집니다", key="pill_cam")
    else:
        pill_file = st.file_uploader("알약 사진을 올리면 아래 2번 항목이 자동 채워집니다", type=["jpg", "jpeg", "png"], key="pill_up")

    if pill_file is None:
        st.session_state["last_pill_file_id"] = ""
    else:
        p_orig, p_proc = prepare_image(pill_file)
        st.image(p_orig, caption="스캔된 알약 이미지", width=260)

        cur_pill_id = f"{pill_file.name}_{pill_file.size}"
        if cur_pill_id != st.session_state["last_pill_file_id"]:
            pill_prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 알약 사진을 보고 아래 항목을 판독해 형식대로 정확히 출력하세요.
            보이지 않는 각인은 추측하지 말고 반드시 '없음'으로 적으세요.

            [추정약품명]
            (각인과 외형으로 추정되는 대표 한국 의약품 핵심명 1개만 적기. 확실치 않으면 '없음')

            [앞면각인]
            (알약 표면에 새겨진 영어/숫자 각인만 띄어쓰기 없이 대문자로 적기. 없으면 '없음')

            [뒷면각인]
            (반대편 각인이 함께 보이면 대문자로 적고, 한 면만 보이거나 각인 문자가 없으면 '없음')

            [색상]
            (다음 중 가장 가까운 1개만 정확히 선택: 하양, 빨강 계열, 초록 계열, 파랑 계열, 보라 계열, 회색, 검정, 투명)

            [모양]
            (다음 중 가장 가까운 1개만 정확히 선택: 원형, 타원형, 장방형, 삼각형, 사각형, 마름모형, 오각형, 육각형, 팔각형, 기타)

            [제형]
            (다음 중 가장 가까운 1개만 정확히 선택: 정제, 경질캡슐, 연질캡슐, 기타)

            [분할선]
            (다음 중 가장 가까운 1개만 정확히 선택: 없음, (+)형, (-)형, 기타)

            [현장브리핑]
            - 판독된 외형·각인 특징 및 추정 약품·구급현장 주의사항 요약
            """
            try:
                with st.spinner("⚡ 알약 각인 · 외형 AI 자동 판독 중..."):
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

        if st.button("🔄 현재 알약 사진 다시 판독하기", key="re_pill", use_container_width=True):
            st.session_state["last_pill_file_id"] = ""
            st.rerun()

    # 2번 섹션: 식별 표시 (앞 · 뒤) 및 약학정보원 외형 체크
    st.divider()
    st.subheader("2. 식별 표시 (앞 · 뒤) 및 약학정보원 외형 선택")
    st.caption("식약처 DB는 각인(앞·뒤) 중심으로 즉시 조회되며, 아래 외형 버튼은 상단 정렬 및 약학정보원 대조용으로 활용됩니다.")

    col_f, col_b = st.columns(2)
    with col_f:
        front_raw = st.text_input(
            "앞면 식별문자 (앞)",
            key="pill_front",
            placeholder="예: 2K, ZX, TYNL",
        )
    with col_b:
        back_raw = st.text_input(
            "뒷면 식별문자 (뒤)",
            key="pill_back",
            placeholder="각인 없으면 비우고 아래 분할선 선택",
        )

    sel_color = single_chip_selector("색상 (약학정보원 기준)", COLOR_OPTIONS, "pill_color")
    sel_shape = single_chip_selector("모양 (약학정보원 기준)", SHAPE_OPTIONS, "pill_shape")

    col_fm, col_ln = st.columns(2)
    with col_fm:
        sel_form = single_chip_selector("제형 (약학정보원 기준)", FORM_OPTIONS, "pill_form")
    with col_ln:
        sel_line = single_chip_selector("분할선 (약학정보원 기준)", LINE_OPTIONS, "pill_line")

    front_clean, back_clean, effective_line = normalize_imprint_inputs(front_raw, back_raw, sel_line)

    # 식약처 DB 실시간 조회
    has_any_input = any([front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line])
    pill_items, db_err_msg = ([], "")
    if data_key and has_any_input:
        pill_items, db_err_msg = search_mfds_pill_safe(
            data_key, front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line
        )

    if st.session_state["auto_fill_kpic_from_mfds"]:
        st.session_state["auto_fill_kpic_from_mfds"] = False
        if not st.session_state["pill_drug_name"] and pill_items:
            st.session_state["pill_drug_name"] = simplify_drug_keyword(pill_items[0].get("ITEM_NAME", ""))

    col_run, col_reset = st.columns([2.2, 1])
    with col_run:
        run_criteria_ai = st.button("🔍 입력·체크된 조건으로 조회 및 AI 판별", type="primary", use_container_width=True)
    with col_reset:
        reset_all = st.button("🔄 초기화", use_container_width=True)

    if reset_all:
        st.session_state["last_pill_file_id"] = ""
        st.session_state["pill_analysis"] = ""
        st.session_state["pill_drug_name"] = ""
        st.session_state["pill_front"] = ""
        st.session_state["pill_back"] = ""
        st.session_state["pill_color"] = None
        st.session_state["pill_shape"] = None
        st.session_state["pill_form"] = None
        st.session_state["pill_line"] = None
        st.session_state["mfds_cache"] = {}
        st.rerun()

    if run_criteria_ai:
        if has_any_input:
            cond_list = []
            if front_clean:
                cond_list.append(f"앞면각인:{front_clean}")
            if back_clean:
                cond_list.append(f"뒷면각인:{back_clean}")
            if sel_color:
                cond_list.append(f"색상:{sel_color}")
            if sel_shape:
                cond_list.append(f"모양:{sel_shape}")
            if sel_form:
                cond_list.append(f"제형:{sel_form}")
            if effective_line:
                cond_list.append(f"분할선:{effective_line}")

            db_context_lines = []
            for it in pill_items[:8]:
                db_context_lines.append(
                    f"- {it.get('ITEM_NAME')} | 각인: 앞[{it.get('PRINT_FRONT') or '-'}] 뒤[{it.get('PRINT_BACK') or '-'}] | 분류: {it.get('CLASS_NAME') or '-'}"
                )
            db_context_str = "\n".join(db_context_lines) if db_context_lines else "DB 직접 매칭 결과 없음"

            criteria_prompt = f"""
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            구급대원이 입력한 낱알 조건과 식약처 DB 조회 후보를 바탕으로 유력 약품과 현장 주의사항을 요약하세요.

            [입력된 낱알 조건]
            {', '.join(cond_list)}

            [식약처 DB 실제 조회 후보]
            {db_context_str}

            아래 양식대로 간결하게 작성하세요 (DB 조회 후보가 있으면 반드시 그 목록을 최우선 근거로 설명할 것):
            [후보약품명]
            (가장 유력한 한국 의약품 핵심명 1개만 적기. 예: 건스모틴, 산도스졸피뎀. 특정 불가하면 '없음')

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
            st.warning("앞·뒤 각인이나 색상·모양·제형·분할선 중 하나 이상을 먼저 입력/선택해 주세요.")

    if st.session_state["pill_analysis"]:
        st.info(st.session_state["pill_analysis"])

    # [별도 섹션 1] 식약처 (MFDS) 낱알식별 공공DB 결과
    st.divider()
    st.subheader("3. 🏛️ 식약처 (MFDS) 낱알식별 공공DB 조회 결과")

    if data_key and has_any_input:
        if front_clean or back_clean:
            imprint_label = f"앞[{front_clean or '-'}] / 뒤[{back_clean or '-'}]"
            st.caption(f"🔎 식약처 각인 기준 조회: {imprint_label}")
        else:
            st.caption("🔎 각인 미입력 상태 — 선택한 색상·모양 기준 식약처 DB 조회")

        if pill_items:
            st.success(f"식약처 등록 의약품 {len(pill_items)}건 조회됨")
            render_mfds_cards(pill_items)
        else:
            st.warning("식약처 DB에서 일치하는 항목을 찾지 못했습니다.")
            if db_err_msg:
                st.error(f"식약처 응답 상세: {db_err_msg}")
    else:
        st.caption("2번에서 각인(앞·뒤)을 입력하고 위 파란색 조회 버튼을 누르면 식약처 등록 약품 사진과 정보가 즉시 표시됩니다.")

    # 원클릭 식약처 API 연결 상태 진단기
    with st.expander("🩺 식약처 API 연결 상태 즉시 테스트"):
        if st.button("테스트 실행 (타이레놀 / ZX 샘플 조회)", key="diag_mfds"):
            if not data_key:
                st.error("Secrets에 DATA_GO_KR_KEY가 비어 있습니다.")
            else:
                with st.spinner("공공데이터포털 서버 통신 테스트 중..."):
                    test_items, _, _, test_err = search_mfds_by_name(data_key, "타이레놀")
                    if test_items:
                        st.success(f"정상 연결됨! 샘플 {len(test_items)}건 수신 성공 (첫 품목: {test_items[0].get('ITEM_NAME')})")
                    else:
                        st.error(f"연결 실패 원인: {test_err}")

    # [별도 섹션 2] 약학정보원 (KPIC) 별도 조회
    st.divider()
    st.subheader("4. 💊 약학정보원 (KPIC) 별도 조회")

    kpic_checklist = []
    if front_clean:
        kpic_checklist.append(f"앞: **{front_clean}**")
    if back_clean:
        kpic_checklist.append(f"뒤: **{back_clean}**")
    if sel_color:
        kpic_checklist.append(f"색상: **{sel_color}**")
    if sel_shape:
        kpic_checklist.append(f"모양: **{sel_shape}**")
    if sel_form:
        kpic_checklist.append(f"제형: **{sel_form}**")
    if sel_line:
        kpic_checklist.append(f"분할선: **{sel_line}**")

    if kpic_checklist:
        st.info("📋 약학정보원 낱알검색 대조용 체크 요약: " + " ｜ ".join(kpic_checklist))

    components.html(
        """
        <a href="https://www.health.kr/searchIdentity/search.asp" target="_blank" style="text-decoration: none;">
          <button type="button" style="width: 100%; padding: 12px 16px; background-color: #0066CC; color: white; border: none; border-radius: 8px; font-size: 15px; font-weight: 700; cursor: pointer;">
            🔍 약학정보원 낱알식별 검색창 바로 열기 (위 체크 조건 입력용)
          </button>
        </a>
        """,
        height=54,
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
        "후보 약품명으로 약학정보원 통합검색 열기",
        key="pill_drug_name",
        placeholder="예: 건스모틴, 산도스졸피뎀, 타이레놀",
    ).strip()

    if pill_kw:
        render_kpic_drug_button(pill_kw)

# ------------------------------------------
# TAB 2: 처방전 · 약봉투 촬영
# ------------------------------------------
with tab_rx:
    st.subheader("1. 처방전 · 약봉투 촬영 (자동 인식)")
    rx_mode = st.radio(
        "촬영 방식",
        ["📁 사진 파일 업로드 (갤러리/PC)", "📸 카메라 바로 촬영 (모바일)"],
        horizontal=True,
        label_visibility="collapsed",
        key="rx_mode_radio",
    )

    rx_file = None
    if "카메라" in rx_mode:
        rx_file = st.camera_input("처방전이나 약봉투를 찍으면 자동으로 검색됩니다", key="rx_cam")
    else:
        rx_file = st.file_uploader("처방전·약봉투 사진을 올리면 자동으로 검색됩니다", type=["jpg", "jpeg", "png"], key="rx_up")

    if rx_file is None:
        st.session_state["last_rx_file_id"] = ""
    else:
        rx_orig, rx_proc = prepare_image(rx_file)
        st.image(rx_orig, caption="스캔된 처방전·약봉투", use_container_width=True)

        cur_rx_id = f"{rx_file.name}_{rx_file.size}"
        if cur_rx_id != st.session_state["last_rx_file_id"]:
            rx_prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 처방전 또는 약봉투 이미지를 판독해 아래 양식대로 핵심만 짧게 작성하세요.
            불확실한 글자는 추측하지 말고 '없음'으로 적으세요.

            [핵심약품명]
            (검색에 쓸 가장 핵심적인 대표 성분명/제품명 1개만 적기. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg' 등은 반드시 제거. 예: 아스피린프로텍트정100mg -> 아스피린)

            [처방 약물 목록 및 추정 기저질환]
            - 식별된 약품명과 추정 기저질환(질병분류기호 포함) 요약

            [구급현장 핵심 주의사항 (레드플래그)]
            - 항응고제/항혈소판제(출혈 경향), 혈압/당뇨약(저혈압·저혈당), 니트로글리세린 금기약(PDE5 억제제 등) 최우선 경고

            [수용문의 · 의료지도용 1줄 요약]
            - 병원 인계 시 바로 읽을 수 있는 한 줄 브리핑
            """
            try:
                with st.spinner("⚡ 처방전 AI 자동 판독 중..."):
                    res = client.models.generate_content(
                        model="gemini-3.5-flash-lite",
                        contents=[rx_prompt, rx_proc],
                        config={"temperature": 0.1, "max_output_tokens": 650},
                    )
                    full_text = res.text
                    st.session_state["rx_analysis"] = full_text
                    st.session_state["last_rx_file_id"] = cur_rx_id

                    core_kw = "없음"
                    if "[핵심약품명]" in full_text:
                        part = full_text.split("[핵심약품명]")[1].split("[")[0].strip()
                        core_kw = part.splitlines()[0].strip().lstrip("- ").strip()

                    st.session_state["rx_drug_name"] = simplify_drug_keyword(core_kw) if core_kw != "없음" else ""
                    st.rerun()
            except Exception as e:
                st.error(f"처방전 자동 분석 오류: {e}")

        if st.button("🔄 현재 사진 다시 판독하기", key="re_rx", use_container_width=True):
            st.session_state["last_rx_file_id"] = ""
            st.rerun()

    if st.session_state["rx_analysis"]:
        st.divider()
        st.subheader("AI 현장 브리핑")
        st.markdown(st.session_state["rx_analysis"])

    # [별도 섹션 1] 식약처 (MFDS)
    st.divider()
    st.subheader("2. 🏛️ 식약처 (MFDS) 의약품 공공DB 결과")
    rx_query = st.text_input(
        "약품명 입력 (스캔 시 자동 입력 / 직접 수정 가능)",
        key="rx_drug_name",
        placeholder="예: 아스피린, 플라빅스, 노바스크",
    ).strip()

    if data_key and rx_query:
        items, total_cnt, used_kw, err_msg = search_mfds_by_name(data_key, rx_query)
        if items:
            st.caption(f"🔎 '{used_kw}' 조회 결과: 총 {total_cnt}건 중 상위 {len(items)}건")
            render_mfds_cards(items)
        else:
            st.warning(f"식약처 DB에서 '{rx_query}' 일치 품목이 없습니다.")
            if err_msg:
                st.error(f"식약처 응답 상세: {err_msg}")
    else:
        st.caption("약품명이 입력되면 식약처 공식 품목·낱알 이미지가 이곳에 표시됩니다.")

    # [별도 섹션 2] 약학정보원 (KPIC)
    st.divider()
    st.subheader("3. 💊 약학정보원 (KPIC) 별도 조회")
    render_kpic_drug_button(rx_query)

    if rx_query:
        encoded_rx = urllib.parse.quote(rx_query)
        st.link_button(
            "🔗 식약처 의약품안전나라 원문 페이지 열기",
            f"https://nedrug.mfds.go.kr/searchDrug?itemName={encoded_rx}",
            use_container_width=True,
        )
