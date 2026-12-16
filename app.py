import streamlit as st
import requests
import urllib.parse
import re
from PIL import Image, ImageOps, ImageEnhance
from google import genai

st.set_page_config(page_title="119 AI 구급 코파일럿", page_icon="🚑", layout="centered")

st.title("🚑 119 AI 구급 코파일럿")
st.caption("약봉투·낱알 비전 스캔 및 식약처 낱알식별 공공DB 연계 시스템")

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "")
data_key = st.secrets.get("DATA_GO_KR_KEY", "")

if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

client = genai.Client(api_key=gemini_key)

# 용량 및 제형 꼬리표 제거 헬퍼 (예: '아스피린프로텍트정100mg' -> '아스피린')
def simplify_drug_keyword(name: str) -> str:
    name = name.split("(")[0].strip()
    # 용량 제거
    name = re.sub(
        r"\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|mg|g|ml|mcg).*$",
        "",
        name,
        flags=re.IGNORECASE,
    ).strip()
    # 흔한 제형/브랜드 수식어 제거 (남는 글자가 2글자 이상일 때만 적용)
    shortened = re.sub(
        r"(프로텍트정|장용정|이알서방정|서방정|구강붕해정|츄어블정|연질캡슐|경질캡슐|정|캡슐|산|액)$",
        "",
        name,
    ).strip()
    return shortened if len(shortened) >= 2 else name

# 식약처 API 캐싱 조회 (부분 일치 + 긴 이름 자동 축약 재검색)
@st.cache_data(ttl=3600, show_spinner=False)
def fetch_mfds_pill_info(api_key: str, query_str: str):
    url = "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService01/getMdcinGrnIdntfcInfoList01"

    if re.search("[가-힣]", query_str):
        # 1차: 입력된 키워드 그대로 부분 일치 검색 (예: '아스피린' 입력 시 아스피린 포함 품목 최대 5건 조회)
        candidates = [query_str]
        short_kw = simplify_drug_keyword(query_str)
        if short_kw != query_str:
            candidates.append(short_kw)

        for kw in candidates:
            params = {
                "serviceKey": api_key,
                "type": "json",
                "numOfRows": 5,
                "pageNo": 1,
                "item_name": kw,
            }
            res = requests.get(url, params=params, timeout=2.5).json()
            body = res.get("body", {})
            items = body.get("items", [])
            if isinstance(items, dict):
                items = [items]
            if items:
                return items, body.get("totalCount", len(items)), kw
        return [], 0, query_str
    else:
        # 영문/숫자 각인 검색 (앞면 -> 뒷면 순차 조회)
        for field in ["print_front", "print_back"]:
            params = {
                "serviceKey": api_key,
                "type": "json",
                "numOfRows": 5,
                "pageNo": 1,
                field: query_str,
            }
            res = requests.get(url, params=params, timeout=2.5).json()
            body = res.get("body", {})
            items = body.get("items", [])
            if isinstance(items, dict):
                items = [items]
            if items:
                return items, body.get("totalCount", len(items)), query_str
        return [], 0, query_str

# 2. 사진 입력
st.subheader("약봉투 · 처방전 · 낱알 촬영")
tab1, tab2 = st.tabs(["📁 사진 파일 업로드 (PC/갤러리)", "📸 카메라 바로 촬영 (모바일)"])

img_file = None
with tab1:
    uploaded = st.file_uploader("약봉투나 알약 사진을 선택하세요", type=["jpg", "jpeg", "png"])
    if uploaded:
        img_file = uploaded
with tab2:
    captured = st.camera_input("카메라로 약봉투 또는 낱알을 찍으세요")
    if captured:
        img_file = captured

if img_file:
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    image.thumbnail((1280, 1280))

    processed_image = ImageEnhance.Contrast(image).enhance(1.35)
    processed_image = ImageEnhance.Sharpness(processed_image).enhance(1.6)

    st.image(image, caption="스캔된 현장 이미지", use_container_width=True)

    if st.button("🔍 AI 약품 식별 및 현장 위험도 분석", type="primary", use_container_width=True):
        prompt = """
        당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
        이미지 속 한글 약품명 또는 알약 각인·외형을 판독해 아래 양식대로 핵심만 짧게 작성하세요.
        불확실하면 추측하지 말고 '없음'으로 적으세요.

        [핵심검색어]
        (식약처 DB 부분검색에 쓸 가장 짧은 대표 성분명 또는 브랜드 핵심어 1개만 적기. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg' 등은 반드시 떼어낼 것. 예: 아스피린프로텍트정100mg -> 아스피린 / 플라빅스정75mg -> 플라빅스 / 타이레놀정500mg -> 타이레놀. 알약만 있어서 이름을 모르면 '없음')

        [알약각인문자]
        (알약 표면 영어/숫자 각인만 띄어쓰기 없이 적기. 예: TYLENOL 또는 JH. 없으면 '없음')

        [식별된 전체 약물 및 추정 기저질환]
        - 약품명(또는 외형·각인) 및 추정 기저질환 요약

        [구급현장 핵심 주의사항 (레드플래그)]
        - 항응고제/항혈소판제(출혈), 혈압/당뇨약, 니트로글리세린 금기약(PDE5 억제제 등) 최우선 경고

        [직접의료지도 · 수용문의용 1줄 요약]
        - 병원 인계 시 바로 읽을 수 있는 한 줄 브리핑
        """
        st.divider()
        st.subheader("AI 현장 브리핑 결과")
        stream_box = st.empty()
        full_text = ""

        try:
            with st.spinner("초고속 판독 중..."):
                response_stream = client.models.generate_content_stream(
                    model="gemini-3.5-flash-lite",
                    contents=[prompt, processed_image],
                    config={"temperature": 0.1, "max_output_tokens": 650},
                )
                for chunk in response_stream:
                    if chunk.text:
                        full_text += chunk.text
                        stream_box.markdown(full_text + "▌")

            stream_box.markdown(full_text)
            st.session_state["analysis_result"] = full_text
            st.session_state["just_streamed"] = True

            # 핵심검색어 추출
            core_kw = "없음"
            if "[핵심검색어]" in full_text:
                part = full_text.split("[핵심검색어]")[1].split("[")[0].strip()
                core_kw = part.splitlines()[0].strip().lstrip("- ").strip()

            # 알약각인문자 추출
            imprint = "없음"
            if "[알약각인문자]" in full_text:
                part2 = full_text.split("[알약각인문자]")[1].split("[")[0].strip()
                imprint = part2.splitlines()[0].strip().lstrip("- ").strip()

            auto_query = simplify_drug_keyword(core_kw) if core_kw != "없음" else (imprint if imprint != "없음" else "")
            st.session_state["db_search_input"] = auto_query

        except Exception as e:
            st.error(f"AI 분석 중 오류가 발생했습니다: {e}")

# 3. 분석 결과 출력 (재렌더링 시 유지)
if "analysis_result" in st.session_state and not st.session_state.pop("just_streamed", False):
    st.divider()
    st.subheader("AI 현장 브리핑 결과")
    st.markdown(st.session_state["analysis_result"])

# 4. 식약처 의약품 낱알식별정보 실시간 조회 (사진 분석 후 자동 입력 + 직접 검색 가능)
st.divider()
st.subheader("식약처 「의약품 낱알식별정보」 실시간 조회")

if "db_search_input" not in st.session_state:
    st.session_state["db_search_input"] = ""

manual_query = st.text_input(
    "약품 핵심어 또는 알약 각인 입력 (예: 아스피린, 플라빅스, TYLENOL)",
    key="db_search_input",
    placeholder="짧은 이름만 입력해도 포함되는 품목이 모두 검색됩니다",
)

if data_key and manual_query.strip():
    query_str = manual_query.strip()
    try:
        items, total_count, used_kw = fetch_mfds_pill_info(data_key, query_str)
        if items:
            st.caption(f"🔎 '{used_kw}' 검색 결과: 총 {total_count}건 중 상위 {len(items)}건 표시")
            for item in items:
                st.info(
                    f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                    f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                    f"**외형·색상:** {item.get('CHART', '-')} ({item.get('DRUG_SHAPE', '-')}, {item.get('COLOR_CLASS1', '-')})\n\n"
                    f"**식별 각인:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}]"
                )
        else:
            st.warning(f"식약처 낱알 DB에서 '{query_str}' 포함 품목이 조회되지 않았습니다. 아래 공식 사이트에서 확인하세요.")
    except Exception:
        st.warning("식약처 API 응답이 지연되고 있습니다. 아래 공식 사이트 바로가기를 이용해 주세요.")

# 5. 기존 의약품 식별 사이트 원클릭 딥링크 연결
st.subheader("공식 의약품 사이트 원문 교차검증")
encoded_name = urllib.parse.quote(manual_query.strip())
col1, col2 = st.columns(2)
with col1:
    st.link_button(
        "🔗 식약처 의약품안전나라 이동",
        f"https://nedrug.mfds.go.kr/searchDrug?itemName={encoded_name}",
        use_container_width=True,
    )
with col2:
    st.link_button(
        "🔗 약학정보원 낱알검색 이동",
        "https://www.health.kr/searchIdentity/search.asp",
        use_container_width=True,
    )
