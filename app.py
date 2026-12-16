import streamlit as st
import requests
import urllib.parse
from PIL import Image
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

# 2. 사진 입력
st.subheader("1. 약봉투 · 처방전 · 낱알 촬영")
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
    image = Image.open(img_file)
    st.image(image, caption="스캔된 현장 이미지", use_container_width=True)

    if st.button("🔍 AI 약품 식별 및 현장 위험도 분석", type="primary", use_container_width=True):
        with st.spinner("이미지 판독 및 식약처 낱알식별 DB 조회 중..."):
            prompt = """
            당신은 119 구급대원을 보조하는 응급의학 AI 코파일럿입니다.
            첨부된 약봉투, 처방전 또는 알약 사진을 분석하여 아래 형식에 맞춰 정확히 답변하세요.
            불확실한 내용은 추측하지 말고 '없음'으로 표기하세요.

            [대표약품명]
            (약봉투/처방전에 적힌 핵심 약품명 1개만 정확히 적기. 예: 아스피린프로텍트정100밀리그램. 알약 사진만 있어서 이름을 모르면 '없음'이라고 적기)

            [알약각인문자]
            (알약 표면에 새겨진 영어/숫자 각인만 적기. 예: TYLENOL 또는 JH. 없으면 '없음')

            [식별된 전체 약물 및 추정 기저질환]
            - 약품명(또는 외형·각인 특징) 및 추정 질환 요약

            [구급현장 핵심 주의사항 (레드플래그)]
            - 항응고제/항혈소판제(출혈 위험), 혈압약/당뇨약, 니트로글리세린 투여 금기 약물(PDE5 억제제 등) 여부를 최우선으로 경고

            [직접의료지도 · 수용문의용 1줄 요약]
            - 병원 인계 시 바로 읽을 수 있는 한 줄 브리핑
            """
            try:
                response = client.models.generate_content(
                    model="gemini-3.5-flash-lite",
                    contents=[prompt, image]
                )
                result_text = response.text
                st.session_state["analysis_result"] = result_text

                # 대표약품명 추출
                drug_name = "없음"
                if "[대표약품명]" in result_text:
                    part = result_text.split("[대표약품명]")[1].split("[")[0].strip()
                    drug_name = part.splitlines()[0].strip().lstrip("- ").strip()
                st.session_state["drug_name"] = drug_name

                # 알약각인문자 추출
                imprint = "없음"
                if "[알약각인문자]" in result_text:
                    part2 = result_text.split("[알약각인문자]")[1].split("[")[0].strip()
                    imprint = part2.splitlines()[0].strip().lstrip("- ").strip()
                st.session_state["imprint"] = imprint

            except Exception as e:
                st.error(f"AI 분석 중 오류가 발생했습니다: {e}")

# 3. 분석 결과 출력
if "analysis_result" in st.session_state:
    st.divider()
    st.subheader("2. AI 현장 브리핑 결과")
    st.markdown(st.session_state["analysis_result"])

    drug_name = st.session_state.get("drug_name", "없음")
    imprint = st.session_state.get("imprint", "없음")

    # 식약처 의약품 낱알식별정보 공공 API 실시간 조회
    if data_key and (drug_name != "없음" or imprint != "없음"):
        st.subheader("3. 식약처 「의약품 낱알식별정보」 실시간 조회")
        try:
            url = "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService01/getMdcinGrnIdntfcInfoList01"
            params = {
                "serviceKey": data_key,
                "type": "json",
                "numOfRows": 3,
                "pageNo": 1
            }

            if drug_name != "없음":
                clean_name = drug_name.split("(")[0].strip()
                params["item_name"] = clean_name
                search_keyword = clean_name
            else:
                params["print_front"] = imprint
                search_keyword = f"각인 '{imprint}'"

            res = requests.get(url, params=params, timeout=5)
            data = res.json()
            items = data.get("body", {}).get("items", [])

            if items:
                for item in items:
                    st.info(
                        f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                        f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                        f"**외형·색상:** {item.get('CHART', '-')} ({item.get('DRUG_SHAPE', '-')}, {item.get('COLOR_CLASS1', '-')})\n\n"
                        f"**식별 각인:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}]"
                    )
            else:
                st.warning(f"식약처 낱알 DB에서 {search_keyword} 일치 항목이 바로 조회되지 않았습니다. 아래 공식 사이트에서 교차 확인하세요.")
        except Exception:
            st.warning("식약처 API 조회 중 일시적 지연이 발생했습니다. 아래 공식 사이트 바로가기를 이용해 주세요.")

    # 기존 의약품 식별 사이트 원클릭 딥링크 연결
    st.subheader("4. 공식 의약품 사이트 원문 교차검증")
    query_word = drug_name if drug_name != "없음" else (imprint if imprint != "없음" else "")
    encoded_name = urllib.parse.quote(query_word)
    col1, col2 = st.columns(2)
    with col1:
        st.link_button(
            "🔗 식약처 의약품안전나라 이동",
            f"https://nedrug.mfds.go.kr/searchDrug?itemName={encoded_name}",
            use_container_width=True
        )
    with col2:
        st.link_button(
            "🔗 약학정보원 낱알검색 이동",
            "https://www.health.kr/searchIdentity/search.asp",
            use_container_width=True
        )

# 4. 보너스 기능: 응급실 수용 요청용 SBAR 자동 생성
st.divider()
st.subheader("5. 응급실 수용 문의 SBAR 자동 생성")
cc = st.text_input("주증상 및 활력징후 입력", placeholder="예: 68세 남, 30분 전 발생한 흉통, BP 90/60, HR 110, SpO2 94%")
if st.button("📋 수용 요청 브리핑 문구 생성", use_container_width=True):
    if cc:
        drug_summary = st.session_state.get("analysis_result", "복용약 정보 없음")
        sbar_prompt = f"""
        구급대원이 응급실에 수용 문의를 할 때 사용할 간결한 SBAR 브리핑을 작성해 줘.
        - 현장 환자 정보: {cc}
        - 약물/병력 분석 결과: {drug_summary}
        형식: [S 상황] / [B 배경·복용약] / [A 평가] / [R 요청사항] 으로 각각 1~2줄씩 핵심만 작성.
        """
        sbar_res = client.models.generate_content(model="gemini-3.5-flash-lite", contents=sbar_prompt)
        st.code(sbar_res.text, language="text")
    else:
        st.warning("주증상 및 활력징후를 먼저 입력해 주세요.")
