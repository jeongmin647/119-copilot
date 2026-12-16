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

# 용량 단위 제거 헬퍼 (식약처 DB 매칭률 향상용)
def clean_drug_name(name: str) -> str:
    name = name.split("(")[0].strip()
    name = re.sub(
        r"\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|mg|g|ml|mcg).*$",
        "",
        name,
        flags=re.IGNORECASE,
    )
    return name.strip()

# 2. 사진 입력
st.subheader("약봉투 · 처방전 · 낱알 촬영")
st.caption("💡 팁: 약품명이나 알약 각인이 화면 중앙에 크게 들어오도록 가까이 찍으면 정확도가 크게 올라갑니다.")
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
    # 스마트폰 세로 촬영 EXIF 회전 보정
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    # 알약 각인 및 흐린 글자 판독용 고대비/선명도 보정 이미지 생성
    enhanced_image = ImageEnhance.Contrast(image).enhance(1.6)
    enhanced_image = ImageEnhance.Sharpness(enhanced_image).enhance(2.2)

    st.image(image, caption="스캔된 현장 이미지 (자동 정방향 보정 완료)", use_container_width=True)

    if st.button("🔍 AI 약품 식별 및 현장 위험도 분석", type="primary", use_container_width=True):
        with st.spinner("고해상도 이미지 판독 및 식약처 낱알식별 DB 조회 중..."):
            prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 첫 번째(원본)와 두 번째(고대비 보정) 이미지를 함께 대조하여 글자와 알약 각인을 판독하세요.
            절대 없는 글자를 추측해서 지어내지 말고, 흐려서 안 보이면 '없음'으로 적으세요.

            [판독단계]
            1단계: 이미지에 보이는 한글 약품명 또는 알약 표면의 영어/숫자 각인, 제형(원형/타원형/캡슐), 색상을 있는 그대로 판독하세요.
            2단계: 판독된 정보를 바탕으로 아래 출력 양식에 맞춰 정확히 작성하세요.

            [대표약품명]
            (약봉투/처방전에 적힌 가장 핵심적인 약품명 1개만 적기. 예: 아스피린프로텍트정. 약봉투 글자가 없고 알약 사진만 있으면 반드시 '없음'으로 적기)

            [알약각인문자]
            (알약 표면에 새겨진 영어 또는 숫자 각인만 띄어쓰기 없이 적기. 예: TYLENOL 또는 JH 또는 500. 각인이 안 보이면 '없음')

            [식별된 전체 약물 및 추정 기저질환]
            - 식별된 약품명(또는 외형·색상·각인)과 추정 기저질환을 명확히 정리

            [구급현장 핵심 주의사항 (레드플래그)]
            - 항응고제/항혈소판제(출혈 경향), 혈압약/당뇨약(저혈압·저혈당), 니트로글리세린 투여 금기 약물(PDE5 억제제 등) 여부를 최우선으로 경고

            [직접의료지도 · 수용문의용 1줄 요약]
            - 의료지도 의사나 응급실에 바로 읽어줄 수 있는 한 줄 브리핑
            """
            try:
                response = None
                last_err = None
                # 상위 모델 우선 호출 후 미지원 시 lite 모델로 자동 전환
                for model_name in ["gemini-3.5-flash", "gemini-3.5-flash-lite"]:
                    try:
                        response = client.models.generate_content(
                            model=model_name,
                            contents=[prompt, image, enhanced_image],
                            config={"temperature": 0.1},
                        )
                        break
                    except Exception as e:
                        last_err = e

                if response is None:
                    raise last_err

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
    st.subheader("AI 현장 브리핑 결과")
    st.markdown(st.session_state["analysis_result"])

    drug_name = st.session_state.get("drug_name", "없음")
    imprint = st.session_state.get("imprint", "없음")

    # 식약처 의약품 낱알식별정보 공공 API 실시간 조회
    st.subheader("식약처 「의약품 낱알식별정보」 실시간 조회")

    default_query = clean_drug_name(drug_name) if drug_name != "없음" else (imprint if imprint != "없음" else "")
    manual_query = st.text_input(
        "식약처 DB 검색어 (AI가 한 글자 틀렸다면 여기서 바로 수정 후 엔터)",
        value=default_query,
        placeholder="예: 아스피린프로텍트정 또는 TYLENOL",
    )

    if data_key and manual_query.strip():
        query_str = manual_query.strip()
        try:
            url = "http://apis.data.go.kr/1471000/MdcinGrnIdntfcInfoService01/getMdcinGrnIdntfcInfoList01"
            items = []

            # 한글이 포함되어 있으면 품목명(item_name)으로 검색
            if re.search("[가-힣]", query_str):
                params = {
                    "serviceKey": data_key,
                    "type": "json",
                    "numOfRows": 3,
                    "pageNo": 1,
                    "item_name": query_str,
                }
                res = requests.get(url, params=params, timeout=5).json()
                items = res.get("body", {}).get("items", [])
            else:
                # 영문/숫자면 앞면 각인(print_front) 먼저 조회 후 없으면 뒷면 각인(print_back) 재조회
                for field in ["print_front", "print_back"]:
                    params = {
                        "serviceKey": data_key,
                        "type": "json",
                        "numOfRows": 3,
                        "pageNo": 1,
                        field: query_str,
                    }
                    res = requests.get(url, params=params, timeout=5).json()
                    items = res.get("body", {}).get("items", [])
                    if items:
                        break

            if items:
                for item in items:
                    st.info(
                        f"**공식 품목명:** {item.get('ITEM_NAME', '-')}\n\n"
                        f"**약효 분류:** {item.get('CLASS_NAME', '정보 없음')}\n\n"
                        f"**외형·색상:** {item.get('CHART', '-')} ({item.get('DRUG_SHAPE', '-')}, {item.get('COLOR_CLASS1', '-')})\n\n"
                        f"**식별 각인:** 앞 [{item.get('PRINT_FRONT') or '-'}] / 뒤 [{item.get('PRINT_BACK') or '-'}]"
                    )
            else:
                st.warning(f"식약처 낱알 DB에서 '{query_str}' 일치 항목이 없습니다. 검색어를 짧게 줄여보거나(예: '아스피린') 아래 공식 사이트에서 확인하세요.")
        except Exception:
            st.warning("식약처 API 조회 중 일시적 지연이 발생했습니다. 아래 공식 사이트 바로가기를 이용해 주세요.")

    # 기존 의약품 식별 사이트 원클릭 딥링크 연결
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
