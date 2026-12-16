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
st.caption("처방전 비전 판독 및 낱알 각인(앞·뒤) 분리 검색 시스템")

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "")
data_key = st.secrets.get("DATA_GO_KR_KEY", "")

if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

client = genai.Client(api_key=gemini_key)

# 세션 상태 초기화
for key, default in [
    ("rx_analysis", ""),
    ("rx_drug_name", ""),
    ("pill_front", ""),
    ("pill_back", ""),
    ("pill_ai_note", ""),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# 용량 및 제형 꼬리표 제거 헬퍼 (예: '아스피린프로텍트정100mg' -> '아스피린')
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

# [기능 B] 낱알 앞1 / 뒤1 각인 기반 식약처 교차 조회
@st.cache_data(ttl=3600, show_spinner=False)
def search_mfds_by_imprint(api_key: str, front_txt: str, back_txt: str):
    versions = ["03", "02", "01"]
    search_plans = []

    if front_txt and back_txt:
        # 1순위: 입력한 앞/뒤 그대로, 2순위: 앞/뒤 반전, 3순위: 앞면만, 4순위: 뒷면만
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

    for ver in versions:
        url = f"http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService{ver}/getMdcinGrnIdntfcInfoList{ver}"
        for plan in search_plans:
            try:
                params = {
                    "serviceKey": api_key,
                    "type": "json",
                    "numOfRows": 5,
                    "pageNo": 1,
                    **plan,
                }
                res = requests.get(url, params=params, timeout=2.5).json()
                items, total = parse_mfds_items(res)
                if items:
                    return items, total
            except Exception:
                continue
    return [], 0

# ==========================================
# 메인 화면 2개 탭 분리 (처방전 스캔 vs 낱알 각인)
# ==========================================
tab_rx, tab_pill = st.tabs(["📄 처방전 · 약봉투 스캔", "💊 낱알 각인 식별 (앞 / 뒤)"])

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
# TAB 2: 약 낱알 식별 (앞면 각인 1 / 뒷면 각인 1 분리)
# ------------------------------------------
with tab_pill:
    st.subheader("1. 알약 각인(이니셜) 입력")
    st.caption("알약 표면에 새겨진 영어·숫자·기호를 앞면 / 뒷면으로 나누어 입력하세요.")

    col_f, col_b = st.columns(2)
    with col_f:
        front_val = st.text_input(
            "앞면 각인 (앞1)",
            key="pill_front",
            placeholder="예: JH, TYLENOL, 100",
        ).strip()
    with col_b:
        back_val = st.text_input(
            "뒷면 각인 (뒤1)",
            key="pill_back",
            placeholder="예: 500, 분할선, 없으면 비움",
        ).strip()

    # 보조 기능: 알약 사진 촬영 시 앞/뒤 각인 자동 추출
    with st.expander("📸 알약 사진 찍어서 앞·뒤 각인 자동 채우기"):
        pill_file = st.file_uploader("알약 클로즈업 사진 업로드 또는 촬영", type=["jpg", "jpeg", "png"], key="pill_img")
        if pill_file:
            p_orig, p_proc = prepare_image(pill_file)
            st.image(p_orig, width=240)
            if st.button("🔍 알약 각인 자동 읽기", use_container_width=True):
                pill_prompt = """
                첨부된 알약 사진에서 표면에 새겨진 각인(이니셜/숫자)과 외형을 판독하세요.
                보이지 않는 면은 추측하지 말고 반드시 '없음'으로 적으세요.

                [앞면각인]
                (사진에 보이는 알약 각인 문자만 띄어쓰기 없이 적기. 없으면 '없음')

                [뒷면각인]
                (반대편 각인이 함께 보이면 적고, 한 면만 보이면 '없음')

                [외형특징]
                (제형·색상·분할선 유무 1줄 요약)
                """
                try:
                    with st.spinner("알약 각인 판독 중..."):
                        p_res = client.models.generate_content(
                            model="gemini-3.5-flash-lite",
                            contents=[pill_prompt, p_proc],
                            config={"temperature": 0.1, "max_output_tokens": 250},
                        )
                        p_text = p_res.text
                        f_ext, b_ext = "", ""
                        if "[앞면각인]" in p_text:
                            raw_f = p_text.split("[앞면각인]")[1].split("[")[0].strip().splitlines()[0].strip()
                            f_ext = "" if raw_f == "없음" else raw_f
                        if "[뒷면각인]" in p_text:
                            raw_b = p_text.split("[뒷면각인]")[1].split("[")[0].strip().splitlines()[0].strip()
                            b_ext = "" if raw_b == "없음" else raw_b

                        st.session_state["pill_front"] = f_ext
                        st.session_state["pill_back"] = b_ext
                        st.session_state["pill_ai_note"] = p_text
                        st.rerun()
                except Exception as e:
                    st.error(f"알약 판독 오류: {e}")

    if st.session_state["pill_ai_note"]:
        st.caption(st.session_state["pill_ai_note"])

    st.divider()
    st.subheader("2. 낱알 식별 검색 결과")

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

    # 식약처 낱알식별 DB 앞1/뒤1 실시간 조회
    if data_key and (front_val or back_val):
        pill_items, pill_total = search_mfds_by_imprint(data_key, front_val, back_val)
        if pill_items:
            st.success(f"식약처 낱알 DB 매칭 결과: 총 {pill_total}건 중 상위 {len(pill_items)}건")
            for item in pill_items:
                st.info(
                    f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                    f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                    f"**외형·색상:** {item.get('CHART', '-')} ({item.get('DRUG_SHAPE', '-')}, {item.get('COLOR_CLASS1', '-')})\n\n"
                    f"**식별 각인:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}]"
                )
        else:
            st.warning("식약처 DB에서 해당 각인 조합이 바로 조회되지 않았습니다. 위 약학정보원 낱알식별 버튼에서 모양·색상과 함께 조회해 보세요.")
