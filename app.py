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
st.caption("처방전·낱알 자동 비전 판독 및 약학정보원·식약처 연계 시스템")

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
    ("last_rx_file_id", ""),
    ("rx_analysis", ""),
    ("rx_drug_name", ""),
    ("last_pill_file_id", ""),
    ("pill_analysis", ""),
    ("pill_drug_name", ""),
    ("pill_front", ""),
    ("pill_back", ""),
    ("pill_color", None),
    ("pill_shape", None),
    ("pill_form", None),
    ("pill_line", None),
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

# 이미지 전처리 (자동 회전 + 1280px 리사이징 + 선명도 보정)
def prepare_image(img_file):
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    image.thumbnail((1280, 1280))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

# 약학정보원 통합검색 원클릭 버튼 렌더러
def render_kpic_drug_button(query_text: str, widget_key: str):
    safe_q = html.escape(query_text, quote=True)
    btn_label = f"💊 약학정보원에서 '{safe_q}' 검색 결과 바로 열기" if query_text else "💊 약학정보원 의약품 통합검색 열기"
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

# [기능 A] 약품명 기반 식약처 조회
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
                res = requests.get(url
