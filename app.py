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
st.caption("처방전 비전 판독 및 낱알 각인·외형(색상/모양/제형/분할선) 식별 시스템")

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "")
data_key = st.secrets.get("DATA_GO_KR_KEY", "")

if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

client = genai.Client(api_key=gemini_key)

# 옵션 상수 정의 (약학정보원 기준)
COLOR_OPTIONS = ["하양", "빨강 계열", "초록 계열", "파랑 계열", "보라 계열", "회색", "검정", "투명"]
SHAPE_OPTIONS = ["원형", "타원형", "장방형", "삼각형", "사각형", "마름모형", "오각형", "육각형", "팔각형", "기타"]
FORM_OPTIONS = ["정제", "경질캡슐", "연질캡슐", "기타"]
LINE_OPTIONS = ["없음", "(+)형", "(-)형", "기타"]

COLOR_GROUP_MAP = {
    "하양": ["하양"],
    "빨강 계열": ["빨강", "노랑", "주황", "분홍", "갈색"],
    "초록 계열": ["초록", "연두", "청록"],
    "파랑 계열": ["파랑", "남색"],
    "보라 계열": ["보라", "자주"],
    "회색": ["회색"],
    "검정": ["검정"],
    "투명": ["투명"],
}

# 세션 상태 초기화
for key, default in [
    ("rx_analysis", ""),
    ("rx_drug_name", ""),
    ("pill_front", ""),
    ("pill_back", ""),
    ("pill_color", None),
    ("pill_shape", None),
    ("pill_form", None),
    ("pill_line", None),
    ("pill_ai_note", ""),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# 버튼형 단일 선택 UI 헬퍼 (Streamlit 버전 호환)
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

# 이미지 전처리 (자동 회전 + 1280px 리사이징 + 선명도 보정)
def prepare_image(img_file):
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    image.thumbnail((1280, 1280))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

# 식약처 API 응답 파싱 헬퍼
def parse_mfds_items(res_json):
    if res_json.get("header", {}).get("resultCode") != "00":
        return [], 0
    body = res_json.get("body", {})
    raw_items = body.get("items", [])
    if isinstance(raw_items, dict):
        items = raw_items.get("item", [raw_items])
        if isinstance(items, dict):
            items = [items]
    elif isinstance(raw_items, list):
        items = raw_items
    else:
        items = []
    return items, body.get("totalCount", len(items))

# [기능 A] 처방전 약품명 기반 식약처 조회
@st.cache_data(ttl=3600, show_spinner=False)
def search_mfds_by_name(api_key: str, drug_query: str):
    versions = ["03", "02", "01"]
    candidates = [drug_query]
    short_kw = simplify_drug_keyword(drug_query)
    if short_kw != drug_query:
        candidates.append(short_kw)

    for ver in versions:
        url = f"http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService{ver}/getMdcinGrnIdntfcInfoList{ver}"
        for kw in candidates:
            try:
                params = {
                    "serviceKey": api_key,
                    "type": "json",
                    "numOfRows": 5,
                    "pageNo": 1,
                    "item_name": kw,
                }
                res = requests.get(url, params=params, timeout=2.5).json()
                items, total = parse_mfds_items(res)
                if items:
                    return items, total, kw
            except Exception:
                continue
    return [], 0, drug_query

# 외형 필터 일치 여부 판별
def match_pill_filters(item: dict, color_grp, shape, form, line) -> bool:
    # 1. 색상 필터
    if color_grp:
        allowed_colors = COLOR_GROUP_MAP.get(color_grp, [color_grp])
        c1 = str(item.get("COLOR_CLASS1") or "")
        c2 = str(item.get("COLOR_CLASS2") or "")
        if not any(c in c1 or c in c2 for c in allowed_colors):
            return False

    # 2. 모양 필터
    if shape:
        item_shape = str(item.get("DRUG_SHAPE") or "")
        if shape == "기타":
            if item_shape in SHAPE_OPTIONS[:-1]:
                return False
        elif shape not in item_shape:
            return False

    # 3. 제형 필터
    if form:
        form_text = f"{item.get('FORM_CODE_NAME') or ''} {item.get('CHART') or ''}"
        if form == "정제":
            if "정" not in form_text or "캡슐" in form_text:
                return False
        elif form == "경질캡슐":
            if "경질" not in form_text:
                return False
        elif form == "연질캡슐":
            if "연질" not in form_text:
                return False
        elif form == "기타":
            if any(k in form_text for k in ["정", "경질", "연질"]):
                return False

    # 4. 분할선 필터
    if line:
        lf = str(item.get("LINE_FRONT") or "").strip()
        lb = str(item.get("LINE_BACK") or "").strip()
        lines_combined = f"{lf} {lb}"
        if line == "없음":
            if "+" in lines_combined or "-" in lines_combined:
                return False
        elif line == "(+)형":
            if "+" not in lines_combined:
                return False
        elif line == "(-)형":
            if "-" not in lines_combined:
                return False
        elif line == "기타":
            if not lines_combined.strip() or "+" in lines_combined or "-" in lines_combined:
                return False

    return True

# [기능 B] 낱알 각인(앞1/뒤1) + 외형(색상/모양/제형/분할선) 통합 식약처 조회
@st.cache_data(ttl=3600, show_spinner=False)
def search_mfds_pill_advanced(api_key: str, front_txt: str, back_txt: str, color_grp, shape, form, line):
    versions = ["03", "02", "01"]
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
        # 각인 없이 모양·색상 버튼만 눌렀을 때
        base_plan = {}
        if shape and shape != "기타":
            base_plan["drug_shape"] = shape
        if color_grp:
            # 해당 계열의 대표 색상 순으로 조회
            for c_name in COLOR_GROUP_MAP.get(color_grp, [])[:3]:
                plan = {**base_plan, "color_class1": c_name}
                search_plans.append(plan)
        elif base_plan:
            search_plans.append(base_plan)

    if not search_plans:
        return [], False

    collected = []
    seen_seqs = set()

    for ver in versions:
        url = f"http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService{ver}/getMdcinGrnIdntfcInfoList{ver}"
        for plan in search_plans:
            try:
                params = {
                    "serviceKey": api_key,
                    "type": "json",
                    "numOfRows": 30,
                    "pageNo": 1,
                    **plan,
                }
                res = requests.get(url, params=params, timeout=3.0).json()
                items, _ = parse_mfds_items(res)
                for it in items:
                    seq = it.get("ITEM_SEQ") or it.get("ITEM_NAME")
                    if seq not in seen_seqs:
                        seen_seqs.add(seq)
                        collected.append(it)
            except Exception:
                continue
        if collected:
            break

    if not collected:
        return [], False

    # 선택한 외형 필터(색상/모양/제형/분할선) 모두 일치하는 항목 우선 필터링
    exact_filtered = [it for it in collected if match_pill_filters(it, color_grp, shape, form, line)]
    if exact_filtered:
        return exact_filtered[:8], True

    # 외형 조건이 너무 좁아서 0건이면 각인 일치 목록을 보조 후보로 반환
    return collected[:5], False

# ==========================================
# 메인 화면 2개 탭 분리 (처방전 스캔 vs 낱알 식별)
# ==========================================
tab_rx, tab_pill = st.tabs(["📄 처방전 · 약봉투 스캔", "💊 낱알 각인 · 외형 식별"])

# ------------------------------------------
# TAB 1: 처방전 · 약봉투 촬영 & 약품명 검색
# ------------------------------------------
with tab_rx:
    st.subheader("1. 처방전 · 약봉투 촬영")
    rx_mode = st.radio(
        "촬영 방식 선택",
        ["📸 카메라 바로 촬영 (모바일)", "📁 사진 파일 업로드 (갤러리/PC)"],
        horizontal=True,
        label_visibility="collapsed",
        key="rx_mode_radio",
    )

    rx_file = None
    if "카메라" in rx_mode:
        rx_file = st.camera_input("처방전이나 약봉투의 약품명 칸을 찍으세요", key="rx_cam")
    else:
        rx_file = st.file_uploader("처방전·약봉투 사진을 선택하세요", type=["jpg", "jpeg", "png"], key="rx_up")

    if rx_file:
        rx_orig, rx_proc = prepare_image(rx_file)
        st.image(rx_orig, caption="촬영된 처방전·약봉투", use_container_width=True)

        if st.button("🔍 처방전 약품 판독 및 위험도 분석", type="primary", use_container_width=True):
            rx_prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 처방전 또는 약봉투 이미지를 판독해 아래 양식대로 핵심만 짧게 작성하세요.
            불확실한 글자는 추측하지 말고 '없음'으로 적으세요.

            [핵심약품명]
            (약학정보원 검색에 쓸 가장 핵심적인 대표 성분명/제품명 1개만 적기. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg' 등은 반드시 제거. 예: 아스피린프로텍트정100mg -> 아스피린)

            [처방 약물 목록 및 추정 기저질환]
            - 식별된 약품명과 추정 기저질환(질병분류기호 포함) 요약

            [구급현장 핵심 주의사항 (레드플래그)]
            - 항응고제/항혈소판제(출혈 경향), 혈압/당뇨약(저혈압·저혈당), 니트로글리세린 금기약(PDE5 억제제 등) 최우선 경고

            [수용문의 · 의료지도용 1줄 요약]
            - 병원 인계 시 바로 읽을 수 있는 한 줄 브리핑
            """
            try:
                with st.spinner("처방전 판독 중..."):
                    res = client.models.generate_content(
                        model="gemini-3.5-flash-lite",
                        contents=[rx_prompt, rx_proc],
                        config={"temperature": 0.1, "max_output_tokens": 650},
                    )
                    full_text = res.text
                    st.session_state["rx_analysis"] = full_text

                    core_kw = "없음"
                    if "[핵심약품명]" in full_text:
                        part = full_text.split("[핵심약품명]")[1].split("[")[0].strip()
                        core_kw = part.splitlines()[0].strip().lstrip("- ").strip()

                    st.session_state["rx_drug_name"] = simplify_drug_keyword(core_kw) if core_kw != "없음" else ""
                    st.rerun()
            except Exception as e:
                st.error(f"처방전 분석 중 오류가 발생했습니다: {e}")

    if st.session_state["rx_analysis"]:
        st.divider()
        st.subheader("AI 현장 브리핑")
        st.markdown(st.session_state["rx_analysis"])

    st.divider()
    st.subheader("2. 약품명 검색 (약학정보원 메인)")
    rx_query = st.text_input(
        "약품명 입력 (스캔 시 자동 입력 / 직접 입력 가능)",
        key="rx_drug_name",
        placeholder="예: 아스피린, 플라빅스, 노바스크",
    ).strip()

    safe_rx = html.escape(rx_query, quote=True)
    rx_btn_label = f"💊 약학정보원에서 '{safe_rx}' 검색 결과 바로 열기" if rx_query else "💊 약학정보원 의약품 통합검색 열기"

    components.html(
        f"""
        <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
          <input type="hidden" name="search_word" value="{safe_rx}" />
          <button type="submit" style="width: 100%; padding: 12px 16px; background-color: #0066CC; color: white; border: none; border-radius: 8px; font-size: 15px; font-weight: 700; cursor: pointer;">
            {rx_btn_label}
          </button>
        </form>
        """,
        height=54,
    )

    if data_key and rx_query:
        with st.expander("📂 식약처 공공DB 품목 요약 보기", expanded=True):
            items, total_cnt, used_kw = search_mfds_by_name(data_key, rx_query)
            if items:
                st.caption(f"🔎 '{used_kw}' 검색 결과: 총 {total_cnt}건 중 상위 {len(items)}건")
                for item in items:
                    st.info(
                        f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                        f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                        f"**식별 각인:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}]"
                    )
            else:
                st.caption(f"식약처 낱알 DB에 '{rx_query}' 일치 항목이 없습니다. 위 약학정보원 버튼을 이용해 주세요.")

# ------------------------------------------
# TAB 2: 약 낱알 식별 (앞1/뒤1 + 색상/모양/제형/분할선)
# ------------------------------------------
with tab_pill:
    st.subheader("1. 식별 표시 (앞1 · 뒤1) 및 외형 선택")
    st.caption("각인이 잘 안 보이거나 없으면 아래 색상·모양·제형·분할선 버튼만 눌러도 검색됩니다.")

    # 사진으로 각인 + 외형 버튼 자동 채우기
    with st.expander("📸 알약 사진 찍어서 각인 · 외형 버튼 자동 채우기"):
        pill_file = st.file_uploader("알약 클로즈업 사진 업로드 또는 촬영", type=["jpg", "jpeg", "png"], key="pill_img")
        if pill_file:
            p_orig, p_proc = prepare_image(pill_file)
            st.image(p_orig, width=220)
            if st.button("🔍 알약 각인 · 외형 자동 인식", use_container_width=True):
                pill_prompt = """
                첨부된 알약 사진을 보고 아래 6개 항목을 정확히 판독해 형식대로 출력하세요.
                보이지 않는 각인은 추측하지 말고 반드시 '없음'으로 적으세요.

                [앞면각인]
                (알약 표면에 새겨진 영어/숫자 각인만 띄어쓰기 없이 적기. 없으면 '없음')

                [뒷면각인]
                (반대편 각인이 함께 보이면 적고, 한 면만 보이면 '없음')

                [색상]
                (다음 중 가장 가까운 1개만 정확히 선택: 하양, 빨강 계열, 초록 계열, 파랑 계열, 보라 계열, 회색, 검정, 투명)

                [모양]
                (다음 중 가장 가까운 1개만 정확히 선택: 원형, 타원형, 장방형, 삼각형, 사각형, 마름모형, 오각형, 육각형, 팔각형, 기타)

                [제형]
                (다음 중 가장 가까운 1개만 정확히 선택: 정제, 경질캡슐, 연질캡슐, 기타)

                [분할선]
                (다음 중 가장 가까운 1개만 정확히 선택: 없음, (+)형, (-)형, 기타)
                """
                try:
                    with st.spinner("알약 각인 및 외형 분석 중..."):
                        p_res = client.models.generate_content(
                            model="gemini-3.5-flash-lite",
                            contents=[pill_prompt, p_proc],
                            config={"temperature": 0.1, "max_output_tokens": 250},
                        )
                        p_text = p_res.text

                        def extract_tag(tag_name):
                            if f"[{tag_name}]" in p_text:
                                return p_text.split(f"[{tag_name}]")[1].split("[")[0].strip().splitlines()[0].strip()
                            return ""

                        raw_f = extract_tag("앞면각인")
                        raw_b = extract_tag("뒷면각인")
                        raw_c = extract_tag("색상")
                        raw_s = extract_tag("모양")
                        raw_fm = extract_tag("제형")
                        raw_ln = extract_tag("분할선")

                        st.session_state["pill_front"] = "" if raw_f in ["", "없음"] else raw_f
                        st.session_state["pill_back"] = "" if raw_b in ["", "없음"] else raw_b
                        st.session_state["pill_color"] = raw_c if raw_c in COLOR_OPTIONS else None
                        st.session_state["pill_shape"] = raw_s if raw_s in SHAPE_OPTIONS else None
                        st.session_state["pill_form"] = raw_fm if raw_fm in FORM_OPTIONS else None
                        st.session_state["pill_line"] = raw_ln if raw_ln in LINE_OPTIONS else None
                        st.session_state["pill_ai_note"] = f"AI 판독 완료: {raw_c} / {raw_s} / {raw_fm} / 분할선({raw_ln})"
                        st.rerun()
                except Exception as e:
                    st.error(f"알약 판독 오류: {e}")

    if st.session_state["pill_ai_note"]:
        st.caption(f"✨ {st.session_state['pill_ai_note']}")

    # 식별 표시 (앞1 / 뒤1)
    col_f, col_b = st.columns(2)
    with col_f:
        front_val = st.text_input(
            "앞면 식별문자 (앞1)",
            key="pill_front",
            placeholder="예: TYNL, JH, 100",
        ).strip()
    with col_b:
        back_val = st.text_input(
            "뒷면 식별문자 (뒤1)",
            key="pill_back",
            placeholder="예: 500, 없으면 비움",
        ).strip()

    # 외형 체크 버튼 (약학정보원 동일 구성)
    sel_color = single_chip_selector("색상", COLOR_OPTIONS, "pill_color")
    sel_shape = single_chip_selector("모양", SHAPE_OPTIONS, "pill_shape")

    col_fm, col_ln = st.columns(2)
    with col_fm:
        sel_form = single_chip_selector("제형", FORM_OPTIONS, "pill_form")
    with col_ln:
        sel_line = single_chip_selector("분할선", LINE_OPTIONS, "pill_line")

    # 조건 초기화 버튼
    if any([front_val, back_val, sel_color, sel_shape, sel_form, sel_line]):
        if st.button("🔄 선택 조건 전체 초기화", use_container_width=True):
            st.session_state["pill_front"] = ""
            st.session_state["pill_back"] = ""
            st.session_state["pill_color"] = None
            st.session_state["pill_shape"] = None
            st.session_state["pill_form"] = None
            st.session_state["pill_line"] = None
            st.session_state["pill_ai_note"] = ""
            st.rerun()

    st.divider()
    st.subheader("2. 낱알 식별 검색 결과")

    # 현재 선택된 조건 요약 표시
    summary_parts = []
    if front_val:
        summary_parts.append(f"앞[{front_val}]")
    if back_val:
        summary_parts.append(f"뒤[{back_val}]")
    if sel_color:
        summary_parts.append(f"색상:{sel_color}")
    if sel_shape:
        summary_parts.append(f"모양:{sel_shape}")
    if sel_form:
        summary_parts.append(f"제형:{sel_form}")
    if sel_line:
        summary_parts.append(f"분할선:{sel_line}")

    if summary_parts:
        st.caption("선택 조건: " + " · ".join(summary_parts))

    # 약학정보원 낱알식별 검색창 바로가기 + 앞/뒤 복사 버튼
    components.html(
        """
        <a href="https://www.health.kr/searchIdentity/search.asp" target="_blank" style="text-decoration: none;">
          <button type="button" style="width: 100%; padding: 12px 16px; background-color: #0066CC; color: white; border: none; border-radius: 8px; font-size: 15px; font-weight: 700; cursor: pointer;">
            💊 약학정보원 낱알식별 검색창 바로 열기
          </button>
        </a>
        """,
        height=54,
    )

    if front_val or back_val:
        c1, c2 = st.columns(2)
        with c1:
            st.caption("앞1 복사")
            st.code(front_val if front_val else "-", language="text")
        with c2:
            st.caption("뒤1 복사")
            st.code(back_val if back_val else "-", language="text")

    # 식약처 낱알식별 DB 통합 조회
    if data_key and summary_parts:
        pill_items, is_exact = search_mfds_pill_advanced(
            data_key, front_val, back_val, sel_color, sel_shape, sel_form, sel_line
        )
        if pill_items:
            if is_exact:
                st.success(f"선택한 각인·외형 조건과 일치하는 약품 {len(pill_items)}건")
            else:
                st.info(f"외형 조건 일부가 다른 각인 일치 후보 {len(pill_items)}건")

            for item in pill_items:
                line_info = f"앞({item.get('LINE_FRONT') or '없음'}) / 뒤({item.get('LINE_BACK') or '없음'})"
                st.info(
                    f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                    f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                    f"**외형·색상:** {item.get('CHART', '-')} ({item.get('DRUG_SHAPE', '-')}, {item.get('COLOR_CLASS1', '-')})\n\n"
                    f"**각인 · 분할선:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}] · 분할선 {line_info}"
                )
        else:
            st.warning("식약처 DB에서 해당 조건과 일치하는 항목이 없습니다. 위 약학정보원 낱알식별 버튼에서 직접 조회해 보세요.")
