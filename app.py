import os
import time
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

BASE_DIR = os.path.dirname(os.path.abspath(__file__))

# 확장자(.png/.jpg/.jpeg/.webp) 자동 탐색 헬퍼
def get_asset_path(filename: str) -> str:
    stem, _ = os.path.splitext(filename)
    candidates = [
        filename,
        f"{stem}.png",
        f"{stem}.jpg",
        f"{stem}.jpeg",
        f"{stem}.webp",
        f"{stem}.PNG",
        f"{stem}.JPG",
    ]
    for cand in candidates:
        p = os.path.join(BASE_DIR, "assets", cand)
        if os.path.exists(p):
            return p
    return os.path.join(BASE_DIR, "assets", filename)

# ==========================================
# 글로벌 UI / 디자인 커스텀 CSS (시스템 테마 자동 추종 + 야간 눈부심 방지)
# ==========================================
st.markdown(
    """
    <style>
      /* 1. Streamlit 기본 메뉴 · 툴바 · 푸터 숨김 */
      #MainMenu, footer, [data-testid="stToolbar"], [data-testid="stDecoration"], [data-testid="stStatusWidget"] {
        visibility: hidden !important;
        display: none !important;
      }

      /* 2. 상·하단 여백 최적화 + 어절 줄바꿈 */
      .block-container {
        padding-top: 2.2rem !important;
        padding-bottom: 96px !important;
      }
      p, div, span, label, button, li {
        word-break: keep-all;
        overflow-wrap: break-word;
      }

      /* 3. 대제목 반응형 크기 */
      @media (min-width: 641px) {
        h1, h1 *, [data-testid="stHeading"] h1 {
          font-size: 2.8rem !important;
          letter-spacing: -0.025em !important;
          line-height: 1.25 !important;
        }
      }
      @media (max-width: 640px) {
        h1, h1 *, [data-testid="stHeading"] h1 {
          font-size: 2.25rem !important;
          letter-spacing: -0.025em !important;
          line-height: 1.22 !important;
        }
      }

      /* 4. 119/의료 전용 메인 버튼 */
      div.stButton > button[kind="primary"] {
        background: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        color: #FFFFFF !important;
        border: none !important;
        border-radius: 11px !important;
        min-height: 46px !important;
        font-weight: 800 !important;
        font-size: 15px !important;
        box-shadow: 0 4px 12px rgba(30, 58, 138, 0.25) !important;
        transition: transform 0.12s ease, box-shadow 0.12s ease !important;
      }
      div.stButton > button[kind="primary"] p {
        color: #FFFFFF !important;
      }
      div.stButton > button[kind="primary"]:hover {
        transform: translateY(-1px) !important;
        box-shadow: 0 6px 16px rgba(30, 58, 138, 0.35) !important;
      }
      div.stButton > button[kind="secondary"] {
        border-radius: 11px !important;
        min-height: 44px !important;
        font-weight: 700 !important;
        border: 1px solid rgba(128, 128, 128, 0.32) !important;
      }

      /* 5. 카드 컨테이너 */
      [data-testid="stVerticalBlockBorderWrapper"] {
        border-radius: 14px !important;
        box-shadow: 0 2px 10px rgba(0, 0, 0, 0.05) !important;
      }

      /* 6. 가로 라디오 버튼 -> 세그먼트 컨트롤 + 동그라미 인디케이터 강제 숨김 */
      div[role="radiogroup"][aria-orientation="horizontal"] {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        gap: 5px !important;
        background: rgba(128, 128, 128, 0.10) !important;
        padding: 4px !important;
        border-radius: 12px !important;
      }
      div[role="radiogroup"][aria-orientation="horizontal"] > label {
        flex: 1 1 auto !important;
        justify-content: center !important;
        padding: 7px 6px !important;
        border-radius: 9px !important;
        margin: 0 !important;
        font-weight: 700 !important;
        transition: background-color 0.15s ease !important;
      }
      div[role="radiogroup"][aria-orientation="horizontal"] > label > div:first-child,
      div[role="radiogroup"][aria-orientation="horizontal"] > label > span:first-child,
      div[role="radiogroup"][aria-orientation="horizontal"] label > div:first-child,
      div[role="radiogroup"][aria-orientation="horizontal"] [data-baseweb="radio"] > div:first-child {
        display: none !important;
        width: 0 !important;
        min-width: 0 !important;
        height: 0 !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: hidden !important;
      }
      div[role="radiogroup"][aria-orientation="horizontal"] > label[data-checked="true"],
      div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) {
        background: #1E3A8A !important;
        color: #FFFFFF !important;
        box-shadow: 0 2px 6px rgba(30, 58, 138, 0.28) !important;
      }
      div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) p {
        color: #FFFFFF !important;
        font-weight: 800 !important;
      }

      /* 7. 상단 슬림 내비게이션 바 (모바일에서도 '🏠 처음으로' + 3탭 한 줄 고정) */
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor),
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        gap: 6px !important;
        margin-bottom: 8px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child,
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) > div[data-testid="stColumn"]:first-child {
        flex: 0 0 88px !important;
        width: 88px !important;
        min-width: 88px !important;
        max-width: 88px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child button,
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) > div[data-testid="stColumn"]:first-child button {
        min-height: 42px !important;
        height: 42px !important;
        width: 100% !important;
        padding: 0 6px !important;
        font-size: 12.5px !important;
        white-space: nowrap !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child,
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) > div[data-testid="stColumn"]:last-child {
        flex: 1 1 auto !important;
        width: auto !important;
        min-width: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child div[role="radiogroup"],
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) > div[data-testid="stColumn"]:last-child div[role="radiogroup"] {
        flex-wrap: nowrap !important;
        overflow-x: auto !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child label,
      div[data-testid="stHorizontalBlock"]:has(.home-btn-wrap) > div[data-testid="stColumn"]:last-child label {
        padding: 6px 5px !important;
        font-size: 12px !important;
        white-space: nowrap !important;
      }
      .slim-nav-anchor {
        display: none !important;
      }

      /* 8. 파일 업로더 성형 */
      [data-testid="stFileUploaderDropzone"] {
        border: 2px dashed rgba(37, 99, 235, 0.45) !important;
        border-radius: 14px !important;
        padding: 16px 12px !important;
        background: rgba(37, 99, 235, 0.04) !important;
      }
      [data-testid="stFileUploaderDropzone"] button {
        border-radius: 9px !important;
        font-weight: 700 !important;
        padding: 6px 14px !important;
      }

      /* 9. 입력칸 · 이미지 */
      div[data-baseweb="input"] {
        border-radius: 10px !important;
      }
      div[data-baseweb="input"]:focus-within {
        border-color: #2563EB !important;
        box-shadow: 0 0 0 2px rgba(37, 99, 235, 0.22) !important;
      }
      [data-testid="stImage"] img {
        border-radius: 10px !important;
        border: 1px solid rgba(128, 128, 128, 0.18) !important;
      }

      /* 10. 홈 신뢰도 배지 */
      .trust-badges {
        display: flex;
        flex-wrap: wrap;
        gap: 6px;
        margin: 4px 0 8px 0;
      }
      .trust-badge {
        display: inline-block;
        padding: 4px 10px;
        border-radius: 999px;
        font-size: 12px;
        font-weight: 700;
      }
      .trust-badge-green {
        background: rgba(16, 185, 129, 0.12);
        color: #047857;
        border: 1px solid rgba(16, 185, 129, 0.30);
      }
      .trust-badge-blue {
        background: rgba(37, 99, 235, 0.10);
        color: #2563EB;
        border: 1px solid rgba(37, 99, 235, 0.25);
      }
      .trust-badge-yellow {
        background: rgba(250, 204, 21, 0.22);
        color: #B45309;
        border: 1px solid rgba(217, 119, 6, 0.45);
      }
      @media (prefers-color-scheme: dark) {
        .trust-badge-green { color: #34D399; }
        .trust-badge-blue { color: #60A5FA; }
        .trust-badge-yellow { color: #FBBF24; }
      }

      /* 11. 조건 칩 + 대기 안내 */
      .cond-chip {
        display: inline-block;
        padding: 3px 9px;
        margin: 2px 4px 2px 0;
        border-radius: 999px;
        font-size: 12.5px;
        font-weight: 700;
        background: rgba(37, 99, 235, 0.12);
        color: #2563EB;
        border: 1px solid rgba(37, 99, 235, 0.24);
      }
      @media (prefers-color-scheme: dark) {
        .cond-chip { color: #93C5FD; }
      }
      .empty-guide {
        padding: 18px 14px;
        border-radius: 12px;
        border: 1.5px dashed rgba(128, 128, 128, 0.35);
        text-align: center;
        font-size: 13.5px;
        opacity: 0.85;
      }

      /* 12. 식약처 카드 알약형 각인 배지 */
      .imprint-row {
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        gap: 6px;
        margin: 6px 0 8px 0;
      }
      .imprint-pill {
        display: inline-flex;
        align-items: center;
        gap: 5px;
        padding: 4px 11px;
        border-radius: 999px;
        background: linear-gradient(180deg, rgba(255,255,255,0.95) 0%, rgba(241,245,249,0.95) 100%);
        border: 1.5px solid #CBD5E1;
        box-shadow: inset 0 -1px 2px rgba(0, 0, 0, 0.06), 0 1px 2px rgba(0, 0, 0, 0.04);
        color: #0F172A;
        font-size: 13px;
      }
      .imprint-side {
        font-size: 11px;
        font-weight: 800;
        color: #64748B;
      }
      .imprint-code {
        font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
        font-weight: 900;
        letter-spacing: 0.05em;
        color: #1E3A8A;
      }
      @media (prefers-color-scheme: dark) {
        .imprint-pill {
          background: linear-gradient(180deg, #1E293B 0%, #0F172A 100%);
          border-color: #475569;
          color: #F8FAFC;
        }
        .imprint-side { color: #94A3B8; }
        .imprint-code { color: #93C5FD; }
      }

      /* 13. 섹션 제목 우측 원형 ? / ✕ 가이드 버튼 */
      div[data-testid="stHorizontalBlock"]:has(.q-btn-anchor) {
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        gap: 8px !important;
        margin-bottom: 4px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.q-btn-anchor) > div[data-testid="stColumn"]:first-child {
        flex: 1 1 auto !important;
        width: auto !important;
        min-width: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.q-btn-anchor) > div[data-testid="stColumn"]:last-child {
        flex: 0 0 38px !important;
        width: 38px !important;
        min-width: 38px !important;
        display: flex !important;
        flex-direction: column !important;
        align-items: flex-end !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.q-btn-anchor) > div[data-testid="stColumn"]:last-child div.stButton {
        width: 34px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.q-btn-anchor) > div[data-testid="stColumn"]:last-child div.stButton > button {
        width: 34px !important;
        height: 34px !important;
        min-width: 34px !important;
        min-height: 34px !important;
        padding: 0 !important;
        border-radius: 999px !important;
        font-size: 15px !important;
        font-weight: 900 !important;
        line-height: 1 !important;
        display: flex !important;
        align-items: center !important;
        justify-content: center !important;
        border: 1.5px solid rgba(148, 163, 184, 0.45) !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.q-btn-open) > div[data-testid="stColumn"]:last-child div.stButton > button {
        background: rgba(37, 99, 235, 0.18) !important;
        border-color: #3B82F6 !important;
        color: #60A5FA !important;
        box-shadow: 0 0 0 2px rgba(59, 130, 246, 0.25) !important;
      }
      .q-btn-anchor {
        display: none !important;
      }

      /* 14. 통일된 3단계 경고 · 부록 카드 */
      .med-card {
        padding: 13px 15px;
        border-radius: 12px;
        margin-bottom: 8px;
        box-shadow: 0 3px 12px rgba(0, 0, 0, 0.08);
      }
      .med-card-header {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 8px;
        margin-bottom: 5px;
      }
      .med-card-title {
        font-weight: 800;
        font-size: 15.5px;
        line-height: 1.35;
      }
      .med-card-badge {
        flex-shrink: 0;
        color: #FFFFFF;
        font-size: 11px;
        font-weight: 800;
        padding: 2px 8px;
        border-radius: 999px;
      }
      .med-card-body {
        font-weight: 700;
        font-size: 13.8px;
        line-height: 1.52;
      }
      .med-card-guide {
        font-size: 12.5px;
        margin-top: 6px;
        font-weight: 600;
        opacity: 0.82;
      }

      .sev-danger {
        background-color: #FEF2F2;
        border: 1px solid rgba(220, 38, 38, 0.24);
        border-left: 6px solid #DC2626;
      }
      .sev-danger .med-card-title { color: #B91C1C; }
      .sev-danger .med-card-body, .sev-danger .med-card-guide { color: #7F1D1D; }
      .sev-danger .med-card-badge { background-color: #DC2626; }

      .sev-warning {
        background-color: #FFFBEB;
        border: 1px solid rgba(217, 119, 6, 0.28);
        border-left: 6px solid #D97706;
      }
      .sev-warning .med-card-title { color: #B45309; }
      .sev-warning .med-card-body, .sev-warning .med-card-guide { color: #78350F; }
      .sev-warning .med-card-badge { background-color: #D97706; }

      .sev-info {
        background-color: #EFF6FF;
        border: 1px solid rgba(37, 99, 235, 0.24);
        border-left: 6px solid #2563EB;
      }
      .sev-info .med-card-title { color: #1D4ED8; }
      .sev-info .med-card-body, .sev-info .med-card-guide { color: #1E3A8A; }
      .sev-info .med-card-badge { background-color: #2563EB; }

      @media (prefers-color-scheme: dark) {
        .sev-danger { background-color: rgba(220, 38, 38, 0.14); border-color: rgba(248, 113, 113, 0.28); border-left-color: #EF4444; }
        .sev-danger .med-card-title { color: #FCA5A5; }
        .sev-danger .med-card-body, .sev-danger .med-card-guide { color: #FEE2E2; }

        .sev-warning { background-color: rgba(217, 119, 6, 0.15); border-color: rgba(251, 191, 36, 0.28); border-left-color: #F59E0B; }
        .sev-warning .med-card-title { color: #FCD34D; }
        .sev-warning .med-card-body, .sev-warning .med-card-guide { color: #FEF3C7; }

        .sev-info { background-color: rgba(37, 99, 235, 0.15); border-color: rgba(96, 165, 250, 0.28); border-left-color: #3B82F6; }
        .sev-info .med-card-title { color: #93C5FD; }
        .sev-info .med-card-body, .sev-info .med-card-guide { color: #DBEAFE; }
      }
    </style>
    """,
    unsafe_allow_html=True,
)
# 화면 전환 시 최상단 이동(1회성 트리거)
if st.session_state.get("scroll_top_on_next_render"):
    st.session_state["scroll_top_on_next_render"] = False
    components.html(
        """
        <script>
        (function() {
          try {
            const pDoc = window.parent.document;
            const mainEl = pDoc.querySelector("section.main") || pDoc.querySelector('[data-testid="stAppViewContainer"]');
            if (mainEl) mainEl.scrollTop = 0;
            if (pDoc.body) pDoc.body.scrollTop = 0;
            if (pDoc.documentElement) pDoc.documentElement.scrollTop = 0;
            window.parent.scrollTo({ top: 0, left: 0, behavior: "instant" });
          } catch (e) {
            window.scrollTo(0, 0);
          }
        })();
        </script>
        """,
        height=0,
    )

# 화면 우측 아래 고정 '맨 위로' 플로팅 버튼 (전체 스크롤 컨테이너 강제 스캔)
components.html(
    """
    <script>
    (function() {
      try {
        const pDoc = window.parent.document;
        const pWin = window.parent;
        const oldBtn = pDoc.getElementById("copilot-scroll-top-btn");
        if (oldBtn) oldBtn.remove();

        const btn = pDoc.createElement("button");
        btn.id = "copilot-scroll-top-btn";
        btn.type = "button";
        btn.innerHTML = "⬆️";
        btn.title = "맨 위로 이동";
        btn.setAttribute("aria-label", "맨 위로 이동");

        Object.assign(btn.style, {
          position: "fixed",
          right: "18px",
          bottom: "80px",
          width: "46px",
          height: "46px",
          borderRadius: "50%",
          border: "1px solid rgba(255, 255, 255, 0.22)",
          backgroundColor: "rgba(30, 58, 138, 0.92)",
          color: "#FFFFFF",
          fontSize: "20px",
          lineHeight: "1",
          display: "flex",
          alignItems: "center",
          justifyContent: "center",
          boxShadow: "0 6px 18px rgba(0, 0, 0, 0.28)",
          cursor: "pointer",
          zIndex: "999999",
          backdropFilter: "blur(6px)",
          transition: "transform 0.15s ease, opacity 0.2s ease",
        });

        btn.addEventListener("mouseenter", function() {
          btn.style.transform = "translateY(-2px) scale(1.04)";
        });
        btn.addEventListener("mouseleave", function() {
          btn.style.transform = "translateY(0) scale(1)";
        });

        btn.addEventListener("click", function(e) {
          e.preventDefault();
          e.stopPropagation();

          const allEls = pDoc.querySelectorAll("*");
          for (let i = 0; i < allEls.length; i++) {
            const el = allEls[i];
            if (el.scrollTop && el.scrollTop > 0) {
              try {
                el.scrollTo({ top: 0, left: 0, behavior: "smooth" });
              } catch (err) {
                el.scrollTop = 0;
              }
            }
          }

          const topBlock =
            pDoc.querySelector('[data-testid="stMainBlockContainer"]') ||
            pDoc.querySelector(".block-container");
          if (topBlock && topBlock.firstElementChild) {
            try {
              topBlock.firstElementChild.scrollIntoView({ behavior: "smooth", block: "start" });
            } catch (err) {}
          }

          try {
            pWin.scrollTo({ top: 0, left: 0, behavior: "smooth" });
          } catch (err) {
            pWin.scrollTo(0, 0);
          }
        });

        pDoc.body.appendChild(btn);
      } catch (e) {}
    })();
    </script>
    """,
    height=0,
)

# 1. API 키 불러오기
gemini_key = st.secrets.get("GEMINI_API_KEY", "")
if not gemini_key:
    st.error("GEMINI_API_KEY가 설정되지 않았습니다. Streamlit Secrets에 키를 입력해 주세요.")
    st.stop()

client = genai.Client(api_key=gemini_key)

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

# 탭 및 스캔 모드 상수
TAB_PILL = "💊 1. 낱알"
TAB_RX = "📄 2. 처방전"
TAB_APPENDIX = "📚 3. 부록"
TAB_OPTIONS = [TAB_PILL, TAB_RX, TAB_APPENDIX]

APP_SUB_WARNING = "⚠️ 주의 • 경고"
APP_SUB_TREATMENT = "🚑 증상별 현장처치"
APP_SUB_OPTIONS = [APP_SUB_WARNING, APP_SUB_TREATMENT]

MODE_SINGLE_PILL = "SINGLE"
MODE_POUCH_PILL = "POUCH"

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

# 2023년 개정 119구급대원 현장응급처치 표준지침 기반 고위험 약물군 (3단계 색상 통일)
REDFLAG_RULES = [
    {
        "id": "ntg_contra",
        "severity": "danger",
        "title": "🚨 NTG(니트로글리세린) 투여 절대 금기 약물",
        "warning": "발기부전치료제(PDE5 억제제) · 폐동맥고혈압약 복용 — 흉통 시에도 NTG 설하투여 절대 금기 (치명적 저혈압 유발)",
        "guideline": "2023년 개정 현장표준지침 225p(흉통) · 531p(Nitroglycerin) · 21p(체크리스트)",
        "sample_imprint": "비아그라정 50mg → 앞 [VGR 50] / 뒤 [PFIZER] · 마름모 · 파랑",
        "keywords": [
            "실데나필", "타다라필", "바데나필", "유데나필", "아바나필", "미로데나필",
            "비아그라", "시알리스", "팔팔", "구구", "자이데나", "엠빅스", "레바티오", "애드서카",
            "발기부전", "폐동맥고혈압",
        ],
        "exclude": [],
    },
    {
        "id": "bleeding_risk",
        "severity": "danger",
        "title": "🩸 출혈 · 지연성 뇌출혈 고위험 (항응고 · 항혈소판제)",
        "warning": "항응고 · 항혈소판제 복용 — 경미한 두부외상 · 낙상에도 두개내 출혈 위험 높음 (중증외상 평가기준 해당, 상급병원 이송 고려)",
        "guideline": "2023년 개정 현장표준지침 14p · 107p(중증외상 항응고 기준) · 249p(급성 뇌졸중의증)",
        "sample_imprint": "플라빅스정 75mg → 앞 [75] / 뒤 [1171] · 원형 · 분홍",
        "keywords": [
            "와파린", "쿠마딘", "리바록사반", "자렐토", "아픽사반", "엘리퀴스",
            "에독사반", "릭시아나", "다비가트란", "프라닥사", "클로피도그렐", "플라빅스",
            "아스피린", "아스트릭스", "티카그렐러", "브릴린타", "프라수그렐", "에피언트",
            "실로스타졸", "프레탈", "항응고", "혈액응고저지", "혈전용해",
        ],
        "exclude": ["아토르바스타틴", "로수바스타틴", "리피토", "크레스토"],
    },
    {
        "id": "hypoglycemia",
        "severity": "warning",
        "title": "🍬 급성 저혈당 쇼크 주의 (인슐린 · 혈당강하제)",
        "warning": "혈당강하제 복용 — 의식저하 · 식은땀 · 경련 시 즉시 혈당 측정 (성인 70mg/dL, 소아 60mg/dL 미만 시 의료지도 하 포도당 투여)",
        "guideline": "2023년 개정 현장표준지침 259p(급성 저혈당 의증) · 529p(Dextrose) · 17p(체크리스트)",
        "sample_imprint": "포시가정 10mg → 앞 [10] / 뒤 [1428] · 마름모 · 노랑",
        "keywords": [
            "인슐린", "글리메피리드", "아마릴", "글리클라지드", "디아미크롱",
            "메트포르민", "글루코파지", "시타글립틴", "자누비아", "리나글립틴", "트라젠타",
            "다파글리플로진", "포시가", "엠파글리플로진", "자디앙", "당뇨병용제",
        ],
        "exclude": [],
    },
    {
        "id": "intoxication_sedation",
        "severity": "warning",
        "title": "⚠️ 중독 · 의식저하 · 호흡억제 주의 (수면진정 · 진통약물)",
        "warning": "수면제 · 항정신병약 · 진통제 계열 — 과다복용(음독) 의심 시 기도개방 · 산소투여, 복용 시각 · 잔여 알약 수 파악 및 약봉투 지참 이송",
        "guideline": "2023년 개정 현장표준지침 387p(중독 표준지침) · 269p(행동 이상 및 자살)",
        "sample_imprint": "스틸녹스정 10mg → 앞 [SN 10] / 뒤 없음 · 장방형 · 하양 · -형",
        "keywords": [
            "졸피뎀", "스틸녹스", "로라제팜", "아티반", "디아제팜", "바리움",
            "알프라졸람", "자낙스", "클로나제팜", "리보트릴", "쿠에티아핀", "쎄로켈",
            "트라마돌", "트리돌", "펜타닐", "옥시코돈", "코데인", "아세트아미노펜", "타이레놀",
            "최면진정제", "정신신경용제",
        ],
        "exclude": [],
    },
    {
        "id": "cardio_hypotension",
        "severity": "info",
        "title": "💓 저혈압 · 서맥 · 실신 감별 주의 (혈압약 · 심혈관약)",
        "warning": "강압제 · 베타차단제 · 항부정맥제 복용 — 실신 시 약물 유발 서맥 · 저혈압 확인, NTG 투여 전 수축기혈압(90mmHg 이하) · 맥박(50회 미만) 확인 필수",
        "guideline": "2023년 개정 현장표준지침 230p(서맥) · 236p(실신) · 225p · 531p(NTG 활력징후 기준)",
        "sample_imprint": "노바스크정 5mg → 앞 [AML 5] / 뒤 없음 · 팔각형 · 하양",
        "keywords": [
            "암로디핀", "노바스크", "니페디핀", "아달라트", "딜티아젬", "헤르벤", "베라파밀",
            "비소프롤롤", "콩코르", "카르베딜롤", "딜라트렌", "프로프라놀롤", "인데놀",
            "메토프롤롤", "아테놀롤", "테놀민", "로사르탄", "코자", "발사르탄", "디오반",
            "텔미사르탄", "미카르디스", "아미오다론", "코다론", "디곡신", "혈압강하제", "부정맥용제",
        ],
        "exclude": [],
    },
]

# 부록 ②: 증상별 현장 기본 처치 가이드 (3단계 색상 통일)
SYMPTOM_TREATMENTS = [
    {
        "severity": "info",
        "title": "💧 저혈압 · 쇼크 ➔ 정맥로 확보 및 수액 처치",
        "criteria": "수축기혈압 90mmHg 미만 또는 빈맥 · 창백 · 식은땀 등 관류저하 징후",
        "actions": [
            "정맥로 확보 후 생리식염수(NS) 등 등장성 수액 투여 (의료지도 기준 준수)",
            "보온 유지 및 앙와위(필요 시 다리 거상) 자세 유지",
            "폐부종 · 심인성 쇼크 의심 시 폐음 청진 후 과다 수액 투여 주의",
        ],
        "guideline": "2023년 개정 현장표준지침 쇼크 · 수액요법 기준",
        "tags": ["저혈압", "쇼크", "수액", "생리식염수", "정맥로", "NS"],
    },
    {
        "severity": "info",
        "title": "🫁 저산소증 · 호흡곤란 ➔ 단계별 산소 투여",
        "criteria": "SpO2 94% 미만, 호흡수 이상, 청색증 또는 호흡곤란 호소",
        "actions": [
            "기본 목표 SpO2 94% 이상: 비강캐뉼라(1~6L) ➔ 단순마스크(6~10L) ➔ 비재호흡마스크(10~15L)",
            "COPD 등 만성 호흡기질환자는 과산소증 주의 (목표 SpO2 88~92%)",
            "호흡부전 · 저환기 진행 시 BVM(백밸브마스크) 보조환기 및 기도유지기 적용",
        ],
        "guideline": "2023년 개정 현장표준지침 호흡곤란 · 산소투여 기준",
        "tags": ["산소", "호흡곤란", "저산소증", "SpO2", "COPD", "BVM"],
    },
    {
        "severity": "danger",
        "title": "🩸 외상 · 출혈 · 두부손상 ➔ 지혈 및 중증외상 평가",
        "criteria": "활동성 출혈, 두부외상, 낙상 또는 항응고 · 항혈소판제 복용 외상 환자",
        "actions": [
            "직접압박 ➔ 압박붕대 ➔ 사지 대량출혈 시 지혈대(토니켓) 적용 및 적용 시각 기록",
            "저체온 예방을 위한 보온 유지 및 필요 시 정맥로 확보",
            "항응고 · 항혈소판제 복용자는 경미한 두부외상도 지연성 뇌출혈 고려해 상급병원 이송",
        ],
        "guideline": "2023년 개정 현장표준지침 14p · 107p(중증외상 항응고 기준)",
        "tags": ["출혈", "지혈", "외상", "두부손상", "토니켓", "항응고"],
    },
    {
        "severity": "warning",
        "title": "🍬 의식저하 · 저혈당 ➔ 혈당 측정 및 포도당 처치",
        "criteria": "원인 불명 의식저하, 식은땀, 어지럼증, 경련 (성인 70 / 소아 60mg/dL 미만)",
        "actions": [
            "의식변화 환자 접촉 시 최우선으로 말초 혈당 측정 시행",
            "의식 명료 · 연하 가능 시 경구 당분(사탕 · 주스 · 포도당 겔) 투여",
            "의식 저하 시 경구 투여 금지(흡인 위험), 정맥로 확보 후 의료지도 하 포도당 정주",
        ],
        "guideline": "2023년 개정 현장표준지침 259p(급성 저혈당) · 529p(Dextrose)",
        "tags": ["저혈당", "의식저하", "혈당", "포도당", "당뇨"],
    },
    {
        "severity": "danger",
        "title": "💓 흉통 · 서맥 · 실신 ➔ 심전도 및 활력징후 감시",
        "criteria": "가슴 통증, 압박감, 어지럼증, 실신, 맥박 50회 미만 또는 불규칙",
        "actions": [
            "안정 자세 유지, 12유도 심전도 신속 확보 및 저산소증 동반 시 산소 투여",
            "NTG 설하투여 전 수축기혈압(90mmHg 초과) · 맥박(50회 이상) · 발기부전약 복용 여부 필수 확인",
            "혈압약 · 베타차단제 복용자의 실신 시 약물 유발 서맥 · 기립성 저혈압 감별",
        ],
        "guideline": "2023년 개정 현장표준지침 225p(흉통) · 230p(서맥) · 236p(실신)",
        "tags": ["흉통", "서맥", "실신", "심전도", "NTG", "혈압약"],
    },
    {
        "severity": "warning",
        "title": "⚡ 경련 · 발작 ➔ 기도 보호 및 2차 손상 방지",
        "criteria": "전신 강직-간대 발작, 발작 후 의식혼미 상태",
        "actions": [
            "사지 강제 억제 및 입안 이물질(손가락 · 거즈 등) 삽입 절대 금지",
            "주변 위험물 제거, 발작 종료 후 분비물 흡인 방지 위해 회복자세(측위) 유지",
            "산소 투여 및 저혈당 · 두부외상 · 약물 중독 동반 여부 확인",
        ],
        "guideline": "2023년 개정 현장표준지침 경련 · 발작 처치 기준",
        "tags": ["경련", "발작", "기도", "회복자세", "측위"],
    },
    {
        "severity": "danger",
        "title": "☠️ 약물 중독 · 음독 ➔ 기도 유지 및 약물 정보 확보",
        "criteria": "수면제 · 진통제 · 농약 등 과다복용 또는 음독 의심",
        "actions": [
            "임의 구토 유발 금지 (식도 손상 · 흡인성 폐렴 위험)",
            "기도개방 · 산소투여 및 의식저하 · 호흡억제 진행 여부 지속 감시",
            "복용 시각 · 추정 복용량 파악 및 남은 약봉투 · 처방전 · 용기 지참 이송",
        ],
        "guideline": "2023년 개정 현장표준지침 387p(중독) · 269p(행동 이상 및 자살)",
        "tags": ["중독", "음독", "과다복용", "기도", "수면제", "약봉투"],
    },
]

def match_guideline_rule_id(badge_text: str) -> str:
    t = badge_text.lower()
    if any(k in t for k in ["230", "236", "서맥", "실신", "혈압약", "저혈압"]):
        return "cardio_hypotension"
    if any(k in t for k in ["225", "531", "흉통", "ntg", "21p", "금기"]):
        return "ntg_contra"
    if any(k in t for k in ["107", "14p", "249", "출혈", "항응고", "항혈소판", "뇌졸중"]):
        return "bleeding_risk"
    if any(k in t for k in ["259", "529", "저혈당", "17p", "dextrose", "포도당", "당뇨"]):
        return "hypoglycemia"
    if any(k in t for k in ["387", "269", "중독", "자살", "음독", "과다복용", "호흡억제"]):
        return "intoxication_sedation"
    return ""

def clean_imprint_key(text: str) -> str:
    if not text:
        return ""
    s = re.sub(r"분할선", "", str(text))
    return re.sub(r"[^A-Z0-9가-힣]", "", s.upper())

def to_similar_imprint(text: str) -> str:
    cleaned = clean_imprint_key(text)
    if not cleaned:
        return ""
    trans_table = str.maketrans({
        "0": "O",
        "1": "I",
        "L": "I",
        "5": "S",
        "8": "B",
    })
    return cleaned.translate(trans_table)

def mask_sensitive_info(text: str) -> str:
    if not text:
        return ""
    masked = re.sub(r"\b\d{6}\s*[-–—]\s*[1-4]\d{6}\b", "******-*******", text)
    masked = re.sub(r"\b\d{6}[1-4]\d{6}\b", "*************", masked)
    masked = re.sub(r"\b01[016789][-\s]?\d{3,4}[-\s]?\d{4}\b", "010-****-****", masked)
    masked = re.sub(
        r"(환자\s*성명|환자\s*이름|수진자\s*성명|수진자명|환자명|성명)\s*[:：]\s*[가-힣]{2,5}",
        r"\1: [개인정보 보호됨]",
        masked,
    )
    return masked

@st.cache_resource(show_spinner=False)
def load_local_pill_db():
    db_path = os.path.join(BASE_DIR, "pills_db.json.gz")
    if not os.path.exists(db_path):
        return []

    with gzip.open(db_path, "rt", encoding="utf-8") as f:
        raw_list = json.load(f)

    indexed = []
    for it in raw_list:
        pf = str(it.get("PRINT_FRONT") or "")
        pb = str(it.get("PRINT_BACK") or "")
        name = str(it.get("ITEM_NAME") or "")
        it["_pf_norm"] = clean_imprint_key(pf)
        it["_pb_norm"] = clean_imprint_key(pb)
        it["_pf_sim"] = to_similar_imprint(pf)
        it["_pb_sim"] = to_similar_imprint(pb)
        it["_name_norm"] = re.sub(r"\s+", "", name).lower()
        it["_c1"] = str(it.get("COLOR_CLASS1") or "")
        it["_c2"] = str(it.get("COLOR_CLASS2") or "")
        it["_color_all"] = f"{it['_c1']} {it['_c2']} {it.get('CHART') or ''}"
        it["_form_all"] = f"{it.get('FORM_CODE_NAME') or ''} {it.get('CHART') or ''}"
        it["_line_all"] = f"{it.get('LINE_FRONT') or ''} {it.get('LINE_BACK') or ''}"
        indexed.append(it)
    return indexed

PILL_DB = load_local_pill_db()

def find_db_sample_item(keywords: list):
    for kw in keywords:
        kw_low = re.sub(r"\s+", "", kw).lower()
        for it in PILL_DB:
            if kw_low in it["_name_norm"] and (it["_pf_norm"] or it["_pb_norm"]):
                return it
    return None

# 세션 상태 초기화
for key, default in [
    ("current_view", "HOME"),
    ("active_tab", TAB_PILL),
    ("appendix_subtab", APP_SUB_WARNING),
    ("pill_scan_target", MODE_SINGLE_PILL),
    ("pill_uploader_ver", 0),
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
    ("prev_pill_sig", None),
    ("auto_fill_kpic_from_mfds", False),
    ("last_rx_file_id", ""),
    ("rx_rotate_deg", 0),
    ("rx_analysis", ""),
    ("rx_drug_list", ""),
    ("appendix_focus_rule", ""),
    ("appendix_solo_only", False),
    ("scroll_top_on_next_render", False),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# 화면 전환 콜백
def go_home():
    st.session_state["current_view"] = "HOME"
    st.session_state["scroll_top_on_next_render"] = True

def go_pill_select():
    st.session_state["current_view"] = "PILL_SELECT"
    st.session_state["scroll_top_on_next_render"] = True

def enter_pill_mode(mode_name: str):
    st.session_state["pill_scan_target"] = mode_name
    st.session_state["active_tab"] = TAB_PILL
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

def enter_tab(tab_name: str):
    st.session_state["current_view"] = "APP"
    st.session_state["active_tab"] = tab_name
    if tab_name == TAB_APPENDIX:
        st.session_state["appendix_solo_only"] = False
    st.session_state["scroll_top_on_next_render"] = True

def jump_to_appendix(rule_id: str):
    st.session_state["current_view"] = "APP"
    st.session_state["appendix_subtab"] = APP_SUB_WARNING
    st.session_state["appendix_focus_rule"] = rule_id
    st.session_state["appendix_solo_only"] = bool(rule_id)
    st.session_state["appendix_search_query"] = ""
    st.session_state["active_tab"] = TAB_APPENDIX
    st.session_state["scroll_top_on_next_render"] = True

def clear_appendix_focus():
    st.session_state["appendix_focus_rule"] = ""
    st.session_state["appendix_solo_only"] = False

# 섹션 제목 + 우측 원형 ? / ✕ 토글 가이드 렌더러
def render_section_with_guide(
    heading_text: str,
    guide_title: str,
    img_filename: str,
    bullets_html: str,
    key_prefix: str,
    help_tooltip: str = "촬영·입력 예시 사진 보기/닫기",
):
    state_key = f"toggle_guide_{key_prefix}"
    if state_key not in st.session_state:
        st.session_state[state_key] = False

    is_open = st.session_state[state_key]
    marker_cls = "q-btn-anchor q-btn-open" if is_open else "q-btn-anchor"

    col_title, col_q = st.columns([9, 1], vertical_alignment="center")
    with col_title:
        st.markdown(
            f"<h3 style='margin: 0; padding: 0; font-size: 1.25rem; font-weight: 800; line-height: 1.3;'>{html.escape(heading_text)}</h3>",
            unsafe_allow_html=True,
        )
    with col_q:
        st.markdown(f"<span class='{marker_cls}'></span>", unsafe_allow_html=True)
        btn_label = "✕" if is_open else "?"
        if st.button(btn_label, key=f"btn_{state_key}", help=help_tooltip):
            st.session_state[state_key] = not is_open
            st.rerun()

    if st.session_state[state_key]:
        img_path = get_asset_path(img_filename)
        with st.container(border=True):
            st.markdown(f"**{guide_title}**")
            if os.path.exists(img_path):
                st.image(img_path, use_container_width=True)
            else:
                st.caption(f"※ 가이드 이미지(`assets/{img_filename}`)가 아직 업로드되지 않았습니다.")
            st.markdown(
                f"<div style='font-size: 13px; line-height: 1.55; opacity: 0.88; margin-top: 6px;'>{bullets_html}</div>",
                unsafe_allow_html=True,
            )

# 고위험 레드플래그 경고창 렌더러 (다크모드 눈부심 완화 적용)
def render_redflag_alerts(drug_names: list, db_items: list, is_single_pill_tab: bool = False, prefix: str = "rf"):
    clean_names = [d.strip().lower() for d in drug_names if d and d.strip()]

    if is_single_pill_tab:
        if clean_names:
            corpus = " ".join(clean_names)
        else:
            if not db_items:
                return
            if len(db_items) > 3:
                st.caption("ℹ️ 동일 각인 품목이 여러 건입니다. 뒷면 각인이나 외형 조건을 추가하면 해당 약물의 주의 경고가 표시됩니다.")
                return
            corpus = " ".join(
                f"{it.get('ITEM_NAME') or ''} {it.get('CLASS_NAME') or ''}".lower()
                for it in db_items
            )
    else:
        corpus_parts = list(clean_names)
        for it in db_items:
            corpus_parts.append(str(it.get("ITEM_NAME") or "").lower())
            corpus_parts.append(str(it.get("CLASS_NAME") or "").lower())
        corpus = " ".join(corpus_parts)

    if not corpus.strip():
        return

    triggered = []
    for rule in REDFLAG_RULES:
        if any(ex in corpus for ex in rule.get("exclude", [])):
            continue
        if any(kw in corpus for kw in rule["keywords"]):
            triggered.append(rule)

    for r in triggered:
        sev_cls = f"sev-{r.get('severity', 'danger')}"
        st.markdown(
            f"""
            <div class="med-card {sev_cls}">
              <div class="med-card-header">
                <div class="med-card-title">{r['title']}</div>
                <span class="med-card-badge">⚠️ 현장 필독</span>
              </div>
              <div class="med-card-body">{r['warning']}</div>
              <div class="med-card-guide">📖 {r['guideline']}</div>
            </div>
            """,
            unsafe_allow_html=True,
        )
        st.button(
            f"📖 {r['guideline']}  ▸ 부록 바로가기",
            key=f"{prefix}_jump_{r['id']}",
            on_click=jump_to_appendix,
            args=(r["id"],),
        )

# AI 현장 브리핑 카드 렌더러
def render_structured_briefing(raw_text: str, prefix: str = "brief"):
    if not raw_text:
        return

    sections = []
    cur_title = ""
    cur_bullets = []

    for line in raw_text.splitlines():
        s = line.strip()
        if not s:
            continue
        header_match = re.match(r"^(?:#+\s*)?\[(.+?)\]\s*$", s)
        if header_match:
            if cur_title or cur_bullets:
                sections.append((cur_title, cur_bullets))
            cur_title = header_match.group(1).strip()
            cur_bullets = []
        else:
            cleaned_bullet = re.sub(r"^[-*•]\s*", "", s)
            cur_bullets.append(cleaned_bullet)

    if cur_title or cur_bullets:
        sections.append((cur_title, cur_bullets))

    for sec_idx, (sec_title, bullets) in enumerate(sections):
        with st.container(border=True):
            if sec_title:
                st.markdown(f"#### 📌 {sec_title}")
            for b_idx, b in enumerate(bullets):
                guide_badge = ""
                g_match = re.search(
                    r"[\[\(]\s*(?:지침\s*[:：]\s*)?((?:2023년\s*개정|지침)[^\]\)]+)[\]\)]",
                    b,
                )
                if g_match:
                    guide_badge = g_match.group(1).strip()
                    b = re.sub(
                        r"\s*[\[\(]\s*(?:지침\s*[:：]\s*)?(?:2023년\s*개정|지침)[^\]\)]+[\]\)]",
                        "",
                        b,
                    ).strip()
                elif "2023년 개정" in b:
                    raw_match = re.search(r"(2023년\s*개정.+)$", b)
                    if raw_match:
                        guide_badge = raw_match.group(1).strip()
                        b = b[:raw_match.start()].rstrip(" :-·")

                escaped_b = html.escape(b)
                escaped_b = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", escaped_b)
                if ":" in escaped_b and "<strong>" not in escaped_b:
                    head, rest = escaped_b.split(":", 1)
                    if len(head.strip()) <= 28:
                        escaped_b = f"<strong>{head.strip()}</strong> : {rest.strip()}"

                if escaped_b:
                    st.markdown(
                        f"<div style='font-size: 15px; line-height: 1.65; margin-bottom: 6px;'>• {escaped_b}</div>",
                        unsafe_allow_html=True,
                    )

                if guide_badge:
                    target_rule_id = match_guideline_rule_id(guide_badge)
                    st.button(
                        f"📖 {guide_badge}  ▸ 부록 바로가기",
                        key=f"{prefix}_guide_btn_{sec_idx}_{b_idx}",
                        on_click=jump_to_appendix,
                        args=(target_rule_id,),
                    )

def single_chip_selector(label: str, options: list, key: str):
    if hasattr(st, "pills"):
        return st.pills(label, options, selection_mode="single", key=key)
    else:
        idx = options.index(st.session_state[key]) + 1 if st.session_state.get(key) in options else 0
        choice = st.radio(label, ["전체(미선택)"] + options, index=idx, horizontal=True)
        val = None if choice == "전체(미선택)" else choice
        st.session_state[key] = val
        return val

# 모바일 갤러리 호환성 확보 (type 확장자 제한 제거 + 초기화 카운터)
def render_image_input(upload_label: str, cam_label: str, key_prefix: str):
    mode_key = f"{key_prefix}_input_mode"
    if mode_key not in st.session_state:
        st.session_state[mode_key] = "📁 촬영 · 앨범"

    mode = st.radio(
        "입력 방식",
        ["📁 촬영 · 앨범", "📸 앱 내 카메라"],
        horizontal=True,
        key=mode_key,
        label_visibility="collapsed",
    )

    ver = st.session_state.get("pill_uploader_ver", 0) if key_prefix in ("pill", "pouch") else 0

    if mode == "📸 앱 내 카메라":
        return st.camera_input(cam_label, key=f"{key_prefix}_cam_{ver}")
    return st.file_uploader(
        upload_label,
        key=f"{key_prefix}_up_{ver}",
    )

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

def normalize_imprint_inputs(front_raw: str, back_raw: str, selected_line):
    inferred_line = selected_line
    cleaned = []

    for raw in [front_raw, back_raw]:
        val = raw.strip()
        if not val:
            cleaned.append("")
            continue

        if val in ["분할선", "분할선있음", "분할선 있음", "일자분할선", "일자", "-", "-형", "(-)형", "/"]:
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
            if not inferred_line:
                if "+" in val:
                    inferred_line = "+형"
                elif any(sep in val for sep in ["-", "/"]):
                    inferred_line = "-형"
            merged = re.sub(r"[\-/·•\s]+", "", val).upper()
            cleaned.append(merged)

    return cleaned[0], cleaned[1], inferred_line

def prepare_image(img_file, rotate_deg: int = 0):
    img_file.seek(0)
    image = ImageOps.exif_transpose(Image.open(img_file)).convert("RGB")
    deg = rotate_deg % 360
    if deg != 0:
        image = image.rotate(-deg, expand=True)
    image.thumbnail((1280, 1280))
    processed = ImageEnhance.Contrast(image).enhance(1.35)
    processed = ImageEnhance.Sharpness(processed).enhance(1.6)
    return image, processed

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

def render_kpic_drug_button(query_text: str):
    safe_q = html.escape(query_text, quote=True)
    btn_label = f"💊 약학정보원에서 '{safe_q}' 통합검색 결과 열기" if query_text else "💊 약학정보원 의약품 통합검색 열기"
    components.html(
        f"""
        <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
          <input type="hidden" name="search_word" value="{safe_q}" />
          <button type="submit" style="width: 100%; padding: 12px 16px; background: linear-gradient(135deg, #1E3A8A, #2563EB); color: #FFFFFF; border: none; border-radius: 10px; font-size: 14px; font-weight: 800; cursor: pointer; box-shadow: 0 3px 10px rgba(30, 58, 138, 0.25);">
            {btn_label}
          </button>
        </form>
        """,
        height=54,
    )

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
              <button type="submit" style="width: 100%; padding: 11px 8px; background: linear-gradient(135deg, #1E3A8A, #2563EB); color: #FFFFFF; border: none; border-radius: 10px; font-size: 13.5px; font-weight: 700; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; box-shadow: 0 2px 8px rgba(30, 58, 138, 0.22);">
                💊 {safe_q} 검색
              </button>
            </form>
            """
        )

    rows = (len(drug_list) + 1) // 2
    grid_height = rows * 50 + 8
    components.html(
        f"""
        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px; font-family: -apple-system, BlinkMacSystemFont, 'Malgun Gothic', sans-serif;">
          {''.join(forms_html)}
        </div>
        """,
        height=grid_height,
    )

def render_mfds_cards(items: list):
    for item in items:
        item_name = item.get("ITEM_NAME") or "-"
        class_name = item.get("CLASS_NAME") or "분류 정보 없음"
        img_url = item.get("ITEM_IMAGE")
        matched_note = item.get("_matched_note", "")
        pf_disp = html.escape(str(item.get("PRINT_FRONT") or "없음"))
        pb_disp = html.escape(str(item.get("PRINT_BACK") or "없음"))

        with st.container(border=True):
            col_img, col_txt = st.columns([1, 2.3])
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
                st.markdown(
                    f"<span style='display:inline-block; padding:2px 8px; border-radius:999px; font-size:11.5px; font-weight:700; background:rgba(37,99,235,0.12); color:#2563EB; border:1px solid rgba(37,99,235,0.25); margin-bottom:2px;'>{html.escape(class_name)}</span>",
                    unsafe_allow_html=True,
                )
                st.markdown(
                    f"""
                    <div class="imprint-row">
                      <span class="imprint-pill"><span class="imprint-side">앞</span><span class="imprint-code">{pf_disp}</span></span>
                      <span class="imprint-pill"><span class="imprint-side">뒤</span><span class="imprint-code">{pb_disp}</span></span>
                    </div>
                    """,
                    unsafe_allow_html=True,
                )
                if matched_note:
                    st.caption(f"✅ {matched_note}")

                line_info = f"앞({item.get('LINE_FRONT') or '없음'}) / 뒤({item.get('LINE_BACK') or '없음'})"
                c_disp = item.get("COLOR_CLASS1") or "-"
                if item.get("COLOR_CLASS2"):
                    c_disp = f"{c_disp}·{item.get('COLOR_CLASS2')}"
                st.caption(f"외형: {item.get('DRUG_SHAPE') or '-'} · {c_disp} · 분할선 {line_info}")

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

def search_local_pill_db(front_txt: str, back_txt: str, color_val, shape_val, form_val, line_val):
    if not PILL_DB:
        return [], False

    f_norm = clean_imprint_key(front_txt)
    b_norm = clean_imprint_key(back_txt)
    targets = [t for t in [f_norm, b_norm] if t]

    f_sim = to_similar_imprint(front_txt)
    b_sim = to_similar_imprint(back_txt)
    sim_targets = [t for t in [f_sim, b_sim] if t]

    selected_vis_count = sum(1 for x in [color_val, shape_val, form_val, line_val] if x)

    strict_matches = []
    fallback_matches = []

    for item in PILL_DB:
        pf = item["_pf_norm"]
        pb = item["_pb_norm"]
        sides = [s for s in [pf, pb] if s]

        pf_s = item["_pf_sim"]
        pb_s = item["_pb_sim"]
        sim_sides = [s for s in [pf_s, pb_s] if s]

        if targets:
            exact_sub = all(any(t in s for s in sides) for t in targets)
            sim_sub = all(any(t in s for s in sim_sides) for t in sim_targets) if not exact_sub else False

            if not exact_sub and not sim_sub:
                continue

            if exact_sub:
                if (f_norm and b_norm and ((f_norm == pf and b_norm == pb) or (f_norm == pb and b_norm == pf))):
                    rank = 0
                elif len(targets) == 1 and targets[0] in sides:
                    rank = 0
                elif all(any(s.startswith(t) for s in sides) for t in targets):
                    rank = 1
                else:
                    rank = 2
            else:
                rank = 3

            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, line_val)
            item_copy = dict(item)
            notes = []
            if rank == 3:
                notes.append("유사문자 보정 일치(0↔O/1↔I↔L/5↔S/8↔B)")
            if hits:
                notes.append(f"식약처 조건 일치 ({', '.join(hits)})")
            if notes:
                item_copy["_matched_note"] = " · ".join(notes)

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

# 콜백 함수들
def apply_pouch_pill(p_obj: dict):
    st.session_state["pill_front"] = p_obj["front"]
    st.session_state["pill_back"] = p_obj["back"]
    st.session_state["pill_color"] = p_obj["color"]
    st.session_state["pill_shape"] = p_obj["shape"]
    st.session_state["pill_form"] = p_obj["form"]
    st.session_state["pill_line"] = p_obj["line"]
    st.session_state["pill_drug_name"] = ""
    st.session_state["pill_analysis"] = ""
    fc, bc, el = normalize_imprint_inputs(p_obj["front"], p_obj["back"], p_obj["line"])
    st.session_state["prev_pill_sig"] = (fc, bc, p_obj["color"], p_obj["shape"], p_obj["form"], el)
    st.session_state["auto_fill_kpic_from_mfds"] = True

def reset_pill_form():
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
    st.session_state["prev_pill_sig"] = None
    st.session_state["pill_uploader_ver"] = st.session_state.get("pill_uploader_ver", 0) + 1

def _apply_db_pill_to_state(item, fallback_f, fallback_b, fallback_shape, fallback_color, drug_label, brief_text):
    if item:
        pf = str(item.get("PRINT_FRONT") or "").strip()
        pb = str(item.get("PRINT_BACK") or "").strip()
        raw_shape = str(item.get("DRUG_SHAPE") or "")
        shape_v = "마름모" if raw_shape in ["마름모", "마름모형"] else (raw_shape if raw_shape in SHAPE_OPTIONS else None)
        raw_c1 = str(item.get("COLOR_CLASS1") or "")
        color_v = raw_c1 if raw_c1 in COLOR_OPTIONS else None
    else:
        pf, pb, shape_v, color_v = fallback_f, fallback_b, fallback_shape, fallback_color

    st.session_state["pill_front"] = pf
    st.session_state["pill_back"] = pb
    st.session_state["pill_shape"] = shape_v
    st.session_state["pill_color"] = color_v
    st.session_state["pill_form"] = None
    st.session_state["pill_line"] = None
    st.session_state["pill_drug_name"] = drug_label
    fc, bc, el = normalize_imprint_inputs(pf, pb, None)
    st.session_state["prev_pill_sig"] = (fc, bc, color_v, shape_v, None, el)
    st.session_state["pill_analysis"] = brief_text
    st.session_state["pill_scan_target"] = MODE_SINGLE_PILL
    st.session_state["active_tab"] = TAB_PILL
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

def apply_sample_tylenol():
    it = find_db_sample_item(["타이레놀8시간", "타이레놀정500", "타이레놀"])
    nm = it.get("ITEM_NAME") if it else "타이레놀정500밀리그램"
    _apply_db_pill_to_state(
        it,
        "TYLENOL", "500", "장방형", "하양",
        "타이레놀",
        (
            "[유력 약품 · 부작용 및 현장표준지침 활용방안]\n"
            f"- 유력 약품 : {nm} (아세트아미노펜 해열·진통제)\n"
            "- 부작용 · 독성 : 과다복용 시 급성 간독성 · 오심 · 구토 유발 (서방정 특성상 혈중농도 지연 상승)\n"
            "- 현장 활용방안 : 음독 의심 시 복용 시각과 복용 정 수 파악 후 약포지 지참 이송 [지침: 2023년 개정 현장표준지침 387p 중독 · 269p 자살]"
        ),
    )

def apply_sample_viagra():
    it = find_db_sample_item(["비아그라정50", "비아그라", "팔팔정50", "팔팔", "실데나필"])
    nm = it.get("ITEM_NAME") if it else "비아그라정50밀리그램"
    kw = simplify_drug_keyword(nm) if it else "비아그라"
    _apply_db_pill_to_state(
        it,
        "VGR 50", "PFIZER", "마름모", "파랑",
        kw,
        (
            "[유력 약품 · 부작용 및 현장표준지침 활용방안]\n"
            f"- 유력 약품 : {nm} (실데나필 · PDE5 억제제)\n"
            "- 부작용 · 주의 : 혈관확장 작용으로 질산염 제제 병용 시 치명적 저혈압 · 쇼크 유발\n"
            "- 현장 활용방안 : 흉통 호소 시에도 NTG 설하투여 절대 금기 및 의료지도 시 복용 사실 최우선 보고 [지침: 2023년 개정 현장표준지침 225p 흉통 · 531p NTG · 21p]"
        ),
    )

def apply_sample_rx():
    st.session_state["rx_drug_list"] = "아스피린, 플라빅스, 노바스크, 리피토, 글루코파지"
    st.session_state["rx_analysis"] = (
        "[처방 약물 전체 목록 및 추정 기저질환]\n"
        "- 아스피린 · 플라빅스 : 이중 항혈소판제 (협심증 · 스텐트 시술 후 혈전 예방)\n"
        "- 노바스크 · 리피토 : 고혈압 및 이상지질혈증 치료제\n"
        "- 글루코파지 : 제2형 당뇨병 혈당강하제\n\n"
        "[약물 부작용 및 2023년 개정 현장표준지침 활용방안]\n"
        "- 출혈 고위험 : 이중 항혈소판제 복용 중이므로 외상 · 낙상 시 지연성 뇌출혈 주의 및 상급병원 이송 [지침: 2023년 개정 현장표준지침 14p · 107p 중증외상 항응고 기준]\n"
        "- 저혈당 감별 : 의식변화 시 성인 70mg/dL 미만 급성 저혈당 우선 확인 후 의료지도 하 포도당 투여 [지침: 2023년 개정 현장표준지침 259p 저혈당 · 529p Dextrose]\n"
        "- NTG 투여 기준 : 혈압약 병용 중이므로 흉통 시 수축기혈압 90mmHg 초과 및 서맥(50회 미만) 확인 필수 [지침: 2023년 개정 현장표준지침 225p 흉통 · 531p NTG]"
    )
    st.session_state["active_tab"] = TAB_RX
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

if not PILL_DB:
    st.warning("⚠️ `pills_db.json.gz` 파일을 찾을 수 없습니다. 깃허브 저장소 최상단에 파일이 업로드되어 있는지 확인해 주세요.")

# ==========================================
# 첫 화면 (HOME): 대형 헤더 + 삼색 신뢰도 배지 + 2분기 카드
# ==========================================
if st.session_state["current_view"] == "HOME":
    st.title("🚑 119 AI 구급 코파일럿")
    st.markdown(
        """
        <div class="trust-badges">
          <span class="trust-badge trust-badge-green">✅ 식약처 DB 실시간 연동</span>
          <span class="trust-badge trust-badge-blue">📖 2023 현장표준지침</span>
          <span class="trust-badge trust-badge-yellow">🔒 개인정보 자동 마스킹</span>
        </div>
        """,
        unsafe_allow_html=True,
    )
    st.divider()
    st.markdown("#### 🔍 현장에 있는 약물 형태를 선택해 주세요")
    st.write("")

    col_pill, col_rx = st.columns(2, gap="medium")

    with col_pill:
        with st.container(border=True):
            st.markdown(
                """
                <div style="text-align: center; padding: 14px 6px 10px 6px;">
                  <div style="font-size: 46px; line-height: 1.1; margin-bottom: 10px;">💊</div>
                  <div style="font-size: 20px; font-weight: 800; margin-bottom: 6px;">1. 알약만 있어요</div>
                  <div style="font-size: 13.5px; opacity: 0.78; line-height: 1.5; min-height: 42px;">
                    낱알 1정 · 약포지 촬영 또는<br/>식별문자(앞·뒤) · 외형으로 고속 조회
                  </div>
                </div>
                """,
                unsafe_allow_html=True,
            )
            st.button(
                "💊 알약 식별 시작하기",
                key="home_go_pill",
                type="primary",
                use_container_width=True,
                on_click=go_pill_select,
            )

    with col_rx:
        with st.container(border=True):
            st.markdown(
                """
                <div style="text-align: center; padding: 14px 6px 10px 6px;">
                  <div style="font-size: 46px; line-height: 1.1; margin-bottom: 10px;">📄</div>
                  <div style="font-size: 20px; font-weight: 800; margin-bottom: 6px;">2. 처방전이 있어요</div>
                  <div style="font-size: 13.5px; opacity: 0.78; line-height: 1.5; min-height: 42px;">
                    처방전·약봉투 촬영으로<br/>다중 약물 · 고위험 경고 일괄 분석
                  </div>
                </div>
                """,
                unsafe_allow_html=True,
            )
            st.button(
                "📄 처방전 스캔 시작하기",
                key="home_go_rx",
                type="primary",
                use_container_width=True,
                on_click=enter_tab,
                args=(TAB_RX,),
            )

    st.write("")
    st.button(
        "📚 부록) 주의 • 경고 및 증상별 현장처치 바로보기",
        key="home_go_appendix",
        use_container_width=True,
        on_click=enter_tab,
        args=(TAB_APPENDIX,),
    )

    with st.expander("🧪 빠른 시연 (샘플 케이스 바로 실행)"):
        hs1, hs2, hs3 = st.columns(3)
        with hs1:
            st.button("시연① 타이레놀", key="home_s1", on_click=apply_sample_tylenol, use_container_width=True)
        with hs2:
            st.button("시연② 흉통 금기약", key="home_s2", on_click=apply_sample_viagra, use_container_width=True)
        with hs3:
            st.button("시연③ 다중 처방전", key="home_s3", on_click=apply_sample_rx, use_container_width=True)

    st.stop()

# ==========================================
# 중간 선택 화면 (PILL_SELECT)
# ==========================================
if st.session_state["current_view"] == "PILL_SELECT":
    st.button("⬅️ 처음으로 돌아가기", key="pill_sel_back_home", on_click=go_home)
    st.markdown("#### 💊 알약 촬영 · 식별 방식을 선택해 주세요")
    st.write("")

    col_single, col_pouch = st.columns(2, gap="medium")

    with col_single:
        with st.container(border=True):
            st.markdown(
                """
                <div style="text-align: center; padding: 14px 6px 10px 6px;">
                  <div style="font-size: 44px; line-height: 1.1; margin-bottom: 10px;">💊</div>
                  <div style="font-size: 19px; font-weight: 800; margin-bottom: 6px;">
                    낱알 1정 식별 <span style="color: #059669; font-size: 14px;">(권장)</span>
                  </div>
                  <div style="font-size: 13.5px; opacity: 0.78; line-height: 1.5; min-height: 48px;">
                    알약 1정 근접 촬영 또는<br/>식별문자(앞·뒤) 직접 입력 — <b>가장 정확함</b>
                  </div>
                </div>
                """,
                unsafe_allow_html=True,
            )
            st.button(
                "💊 낱알 1정 식별하기 (권장)",
                key="sel_go_single",
                type="primary",
                use_container_width=True,
                on_click=enter_pill_mode,
                args=(MODE_SINGLE_PILL,),
            )

    with col_pouch:
        with st.container(border=True):
            st.markdown(
                """
                <div style="text-align: center; padding: 14px 6px 10px 6px;">
                  <div style="font-size: 44px; line-height: 1.1; margin-bottom: 10px;">📦</div>
                  <div style="font-size: 19px; font-weight: 800; margin-bottom: 6px;">
                    약포지 여러 알 <span style="color: #DC2626; font-size: 14px;">(비권장)</span>
                  </div>
                  <div style="font-size: 13.5px; color: #DC2626; line-height: 1.5; min-height: 48px;">
                    비닐 빛 반사 · 알약 뒤집힘 등으로<br/><b>인식률이 낮습니다</b> (보조용)
                  </div>
                </div>
                """,
                unsafe_allow_html=True,
            )
            st.button(
                "📦 약포지 스캔하기 (비권장)",
                key="sel_go_pouch",
                use_container_width=True,
                on_click=enter_pill_mode,
                args=(MODE_POUCH_PILL,),
            )
    st.stop()

# 초슬림 1줄 타이틀 바
st.markdown(
    """
    <div style="display:flex; align-items:center; justify-content:space-between; padding: 2px 4px 8px 4px;">
      <span style="font-weight:900; font-size:17px; letter-spacing:-0.02em;">🚑 119 AI 구급 코파일럿</span>
      <span style="font-size:11.5px; font-weight:700; opacity:0.65;">식약처 DB · 2023 표준지침</span>
    </div>
    """,
    unsafe_allow_html=True,
)

# ==========================================
# 상단 슬림 내비게이션 바 (처음 버튼 + 3탭 한 줄 고정)
# ==========================================
nav_c1, nav_c2 = st.columns([1.4, 7.6], vertical_alignment="center")
with nav_c1:
    st.markdown("<span class='slim-nav-anchor'></span>", unsafe_allow_html=True)
    st.button("🏠 처음", key="btn_go_home", on_click=go_home, help="홈으로 이동", use_container_width=True)
with nav_c2:
    selected_tab = st.radio(
        "메뉴 선택",
        TAB_OPTIONS,
        horizontal=True,
        key="active_tab",
        label_visibility="collapsed",
    )

# ------------------------------------------
# TAB 1: 약 낱알 식별
# ------------------------------------------
if selected_tab == TAB_PILL:
    st.radio(
        "스캔 모드",
        [MODE_SINGLE_PILL, MODE_POUCH_PILL],
        format_func=lambda x: "💊 낱알 1정 (권장)" if x == MODE_SINGLE_PILL else "📦 약포지 (비권장)",
        horizontal=True,
        key="pill_scan_target",
        label_visibility="collapsed",
    )
    is_single_mode = (st.session_state.get("pill_scan_target", MODE_SINGLE_PILL) == MODE_SINGLE_PILL)

    if is_single_mode:
        render_section_with_guide(
            "1. 낱알 1정 촬영",
            "📸 촬영 가이드 (낱알 vs 약포지)",
            "guide_single_vs_pouch.png",
            "• <b>권장:</b> 낱알 1정만 바닥에 두고 근접 촬영<br/>• <b>비권장:</b> 약포지 비닐은 빛 반사·겹침으로 인식률 저하",
            "single_pill",
            "올바른 알약 촬영 예시 보기/닫기",
        )

        pill_file = render_image_input(
            "📸 알약 1정 촬영 또는 앨범 선택",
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

            cur_pill_id = f"{getattr(pill_file, 'file_id', pill_file.name)}_{pill_file.size}_{cur_deg}"
            if cur_pill_id != st.session_state["last_pill_file_id"]:
                pill_prompt = """
                당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
                첨부된 알약 사진을 보고 대한민국 식약처(MFDS) 낱알식별 기준 및 「2023년 개정 119구급대원 현장응급처치 표준지침」에 맞춰 출력하세요.

                [분할선 오판독 방지 절대 규칙]
                1. 알약을 반으로 쪼개기 위해 파여 있는 음각 분할선(일자 '-' 또는 십자 '+')은 절대 문자가 아닙니다. 이를 '1', 'I', 'L', 'T', '-', '+', '/' 등의 각인 문자로 읽지 마세요.
                2. 분할선 위아래로 두 줄 각인이 있으면 분할선을 제외하고 위→아래 순서대로 붙여서 적으세요. (예: 위 DW / 아래 LXN → DWLXN)
                3. 보이지 않는 각인은 추측하지 말고 반드시 '없음'으로 적으세요.

                [추정약품명]
                (각인과 외형으로 추정되는 대표 한국 의약품 핵심명 1개만 적기. 예: 타이레놀, 아스피린, 노바스크. 확실치 않으면 '없음')

                [앞면각인]
                (알약 표면에 새겨진 영어/숫자 각인만 대문자로 적기. 분할선·가운뎃점(·)·하이픈(-)·슬래시(/) 제거. 없으면 '없음')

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

                [유력 약품 · 부작용 및 현장표준지침 활용방안]
                - 유력 약품 : (추정 약품명과 성분·효능을 1줄로 간결하게)
                - 부작용 · 독성 : (주요 부작용 및 과다복용 독성 징후를 1줄로 간결하게)
                - 현장 활용방안 : (구급현장 처치·이송 포인트를 1줄로 쓰고, 해당 시 끝에 대괄호로 실제 페이지 표기: [지침: 2023년 개정 현장표준지침 225p/531p 흉통·NTG금기], [지침: 2023년 개정 현장표준지침 259p/529p 급성저혈당], [지침: 2023년 개정 현장표준지침 249p/107p 뇌졸중·항응고출혈], [지침: 2023년 개정 현장표준지침 230p/236p 서맥·실신], [지침: 2023년 개정 현장표준지침 387p 중독])
                """
                with st.status("⚡ AI 알약 판독 진행 중...", expanded=True) as status:
                    try:
                        st.write("① 이미지 선명도 · 대비 보정 완료")
                        st.write("② 각인 문자 · 분할선 · 외형 AI 판독 중...")
                        p_res = call_gemini_safe(
                            [pill_prompt, p_proc],
                            {"temperature": 0.1, "max_output_tokens": 450},
                        )
                        p_text = mask_sensitive_info(p_res.text)

                        st.write("③ 식약처 낱알 DB · 2023 표준지침 대조 중...")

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

                        sec_marker = "[유력 약품 · 부작용 및 현장표준지침 활용방안]"
                        brief = (sec_marker + "\n" + p_text.split(sec_marker)[1].strip()) if sec_marker in p_text else ""

                        new_f = "" if raw_f in ["", "없음"] else raw_f.upper()
                        new_b = "" if raw_b in ["", "없음"] else raw_b.upper()
                        new_c = raw_c if raw_c in COLOR_OPTIONS else None
                        new_s = raw_s if raw_s in SHAPE_OPTIONS else None
                        new_fm = raw_fm if raw_fm in FORM_OPTIONS else None
                        new_ln = raw_ln if raw_ln in LINE_OPTIONS else None

                        st.session_state["last_pill_file_id"] = cur_pill_id
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(raw_drug) if raw_drug not in ["", "없음"] else ""
                        st.session_state["pill_front"] = new_f
                        st.session_state["pill_back"] = new_b
                        st.session_state["pill_color"] = new_c
                        st.session_state["pill_shape"] = new_s
                        st.session_state["pill_form"] = new_fm
                        st.session_state["pill_line"] = new_ln
                        fc, bc, el = normalize_imprint_inputs(new_f, new_b, new_ln)
                        st.session_state["prev_pill_sig"] = (fc, bc, new_c, new_s, new_fm, el)
                        st.session_state["pill_analysis"] = brief
                        st.session_state["auto_fill_kpic_from_mfds"] = True

                        status.update(label="✅ 알약 판독 및 DB 대조 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 알약 자동 판독 오류", state="error", expanded=True)
                        st.error(f"알약 자동 판독 오류: {e}")

            render_rotation_controls("pill_rotate_deg", "last_pill_file_id", "pill")

    else:
        render_section_with_guide(
            "1. 약포지 스캔 (비권장)",
            "⚠️ 약포지 촬영 주의 예시",
            "guide_single_vs_pouch.png",
            "• 비닐 빛 반사와 알약 겹침을 최소화해 평평하게 촬영해 주세요.",
            "pouch_pill",
            "약포지 촬영 주의 예시 보기/닫기",
        )
        st.warning("⚠️ **비권장 기능:** 비닐 빛 반사·겹침·뒤집힌 알약 때문에 인식률이 낮습니다. 가급적 **낱알 1정 촬영** 또는 아래 **식별문자 직접 입력**을 이용해 주세요.")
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

            cur_pouch_id = f"{getattr(pouch_file, 'file_id', pouch_file.name)}_{pouch_file.size}_{cur_p_deg}"
            if cur_pouch_id != st.session_state["last_pouch_file_id"]:
                pouch_prompt = """
                당신은 119 구급대원을 보조하는 의약품 외형 분리 AI입니다.
                사진 속 약포지(또는 한 화면)에 있는 각각의 알약들을 하나씩 분리해 식약처(MFDS) 낱알검색 기준으로 JSON 배열로만 출력하세요.
                음각 분할선(-, +)은 절대 문자(1, I, T 등)로 읽지 마세요.

                각 객체 형식:
                {
                  "front": "표면에 보이는 영어/숫자 각인 (대문자, 분할선 위아래 두 줄 각인은 위→아래 순서대로 합치고 ·/-/공백 제거. 예: D·W / LXN → DWLXN. 없으면 '')",
                  "back": "반대편 각인이 보이면 기재 (없으면 '')",
                  "color": "식약처 16색 중 1개만: 하양, 노랑, 주황, 분홍, 빨강, 갈색, 연두, 초록, 청록, 파랑, 남색, 자주, 보라, 회색, 검정, 투명",
                  "shape": "식약처 모양 중 1개만: 원형, 타원형, 반원형, 삼각형, 사각형, 마름모, 장방형, 오각형, 육각형, 팔각형, 기타",
                  "form": "식약처 제형 중 1개만: 정제, 경질, 연질, 기타",
                  "line": "식약처 분할선 중 1개만: 없음, +형, -형, 기타",
                  "note": "각인 유무 또는 뒤집힘 여부 등 1줄 현장 메모"
                }
                """
                with st.status("⚡ 약포지 알약 분리 분석 중...", expanded=True) as status:
                    try:
                        st.write("① 약포지 이미지 선명도 보정 완료")
                        st.write("② 개별 알약 위치 · 외형 · 각인 분리 중...")
                        po_res = call_gemini_safe(
                            [pouch_prompt, po_proc],
                            {
                                "temperature": 0.1,
                                "max_output_tokens": 900,
                                "response_mime_type": "application/json",
                            },
                        )
                        st.write("③ 식약처 검색 조건 정규화 완료")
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
                            note_val = mask_sensitive_info(str(p_item.get("note") or "").strip())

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
                        status.update(label=f"✅ 총 {len(clean_pills)}개 알약 분리 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 약포지 분리 분석 오류", state="error", expanded=True)
                        st.error(f"약포지 분리 분석 오류: {e}")

            render_rotation_controls("pouch_rotate_deg", "last_pouch_file_id", "pouch")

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
                        st.button(
                            f"🔍 {idx}번 조건 적용",
                            key=f"apply_pouch_{idx}",
                            on_click=apply_pouch_pill,
                            args=(p_obj,),
                            use_container_width=True,
                        )

    st.divider()
    render_section_with_guide(
        "2. 식별문자(앞·뒤) 입력 · 조회",
        "💡 분할선 · 두 줄 각인 입력 예시",
        "guide_score_line.png",
        "• <b>음각 분할선(-, +)은 글자가 아닙니다.</b><br/>• 위 <code>DW</code> / 아래 <code>LXN</code> ➔ <b><code>DWLXN</code></b>으로 붙여서 입력 (기호를 넣어도 자동 보정됨)",
        "score_line",
        "분할선·두 줄 각인 입력 예시 보기/닫기",
    )
    st.caption("※ 분할선 위아래 두 줄 각인은 붙여서 입력(예: `DWLXN`) · 유사 문자(`0↔O`, `1↔I↔L`, `5↔S`, `8↔B`) 자동 보정")

    col_f, col_b = st.columns(2)
    with col_f:
        front_raw = st.text_input(
            "앞면 식별문자 (앞)",
            key="pill_front",
            placeholder="예: TYLENOL, DWLXN, AML 5",
        )
    with col_b:
        back_raw = st.text_input(
            "뒷면 식별문자 (뒤)",
            key="pill_back",
            placeholder="예: 500, 1171 (없으면 비움)",
        )

    # 외형 조건 (접힘 없이 항상 표시)
    with st.container(border=True):
        st.markdown("**🎨 외형 조건 선택 (모양 · 색상 · 제형 · 분할선)**")
        sel_shape = single_chip_selector("모양선택", SHAPE_OPTIONS, "pill_shape")
        sel_color = single_chip_selector("색상선택 (식약처 16색 기준)", COLOR_OPTIONS, "pill_color")
        col_fm, col_ln = st.columns(2)
        with col_fm:
            sel_form = single_chip_selector("제형선택", FORM_OPTIONS, "pill_form")
        with col_ln:
            sel_line = single_chip_selector("분할선", LINE_OPTIONS, "pill_line")

    front_clean, back_clean, effective_line = normalize_imprint_inputs(front_raw, back_raw, sel_line)

    cur_pill_sig = (front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line)
    if st.session_state["prev_pill_sig"] is not None and st.session_state["prev_pill_sig"] != cur_pill_sig:
        st.session_state["pill_drug_name"] = ""
        st.session_state["pill_analysis"] = ""
    st.session_state["prev_pill_sig"] = cur_pill_sig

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
        run_criteria_ai = st.button("🔍 AI 후보 약품 · 표준지침 판별", type="primary", use_container_width=True)
    with col_reset:
        st.button("🔄 초기화", on_click=reset_pill_form, use_container_width=True)

    render_redflag_alerts([st.session_state.get("pill_drug_name", "")], pill_items, is_single_pill_tab=True, prefix="pill_rf")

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
            with st.status("⚡ 식약처 DB 대조 및 표준지침 분석 중...", expanded=True) as status:
                try:
                    st.write(f"① 식약처 DB 후보 {len(pill_items)}건 추출 완료")
                    st.write("② 2023 현장표준지침 기반 유력 약품 · 주의사항 요약 중...")
                    c_res = call_gemini_safe(
                        [criteria_prompt],
                        {"temperature": 0.1, "max_output_tokens": 500},
                    )
                    c_text = mask_sensitive_info(c_res.text)
                    raw_cand = ""
                    if "[후보약품명]" in c_text:
                        raw_cand = c_text.split("[후보약품명]")[1].split("[")[0].strip().splitlines()[0].strip()

                    sec_marker = "[유력 약품 · 부작용 및 현장표준지침 활용방안]"
                    if sec_marker in c_text:
                        brief_cand = sec_marker + "\n" + c_text.split(sec_marker)[1].strip()
                    else:
                        brief_cand = c_text

                    if raw_cand and raw_cand != "없음":
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(raw_cand)
                    elif pill_items:
                        st.session_state["pill_drug_name"] = simplify_drug_keyword(pill_items[0].get("ITEM_NAME", ""))
                    st.session_state["pill_analysis"] = brief_cand
                    status.update(label="✅ 후보 약품 판별 완료!", state="complete", expanded=False)
                    st.rerun()
                except Exception as e:
                    status.update(label="❌ 후보 약품 판별 오류", state="error", expanded=True)
                    st.error(f"후보 약품 판별 오류: {e}")
        else:
            st.warning("앞·뒤 각인이나 모양·색상·제형·분할선 중 하나 이상을 먼저 입력/선택해 주세요.")

    if st.session_state["pill_analysis"]:
        render_structured_briefing(st.session_state["pill_analysis"], prefix="pill")

    st.divider()
    st.subheader("3. 🏛️ 식약처(MFDS) 낱알 DB 결과")

    if has_any_input:
        active_conds = []
        if front_clean:
            active_conds.append(f"앞: {front_clean}")
        if back_clean:
            active_conds.append(f"뒤: {back_clean}")
        if sel_shape:
            active_conds.append(f"모양: {sel_shape}")
        if sel_color:
            active_conds.append(f"색상: {sel_color}")
        if sel_form:
            active_conds.append(f"제형: {sel_form}")
        if effective_line:
            active_conds.append(f"분할선: {effective_line}")

        chips_html = "".join(f"<span class='cond-chip'>{html.escape(c)}</span>" for c in active_conds)
        st.markdown(f"<div style='margin-bottom: 8px;'>{chips_html}</div>", unsafe_allow_html=True)

        if pill_items:
            if is_strict_match:
                st.success(f"선택한 식약처 조건과 정확히 일치하는 의약품 **{len(pill_items)}건** 매칭됨")
            else:
                st.info(f"각인(유사문자 보정 포함) 일치 의약품 **{len(pill_items)}건** 조회됨")
            render_mfds_cards(pill_items)
        else:
            st.warning("식약처 DB에서 일치하는 항목을 찾지 못했습니다.")
    else:
        st.markdown(
            "<div class='empty-guide'>💊 위 2번 칸에 <b>식별문자(앞·뒤)</b>를 입력하거나 사진을 찍으면<br/><b>0.01초 만에</b> 식약처 등록 의약품 사진과 정보가 표시됩니다.</div>",
            unsafe_allow_html=True,
        )

    st.divider()
    st.subheader("4. 🔗 식약처 원문 · 약학정보원 조회")

    st.link_button(
        "🏛️ 식약처 의약품안전나라 낱알검색 바로 열기 (도안·장축 상세검색)",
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

    st.divider()
    with st.expander("🧪 시연용 샘플 케이스 불러오기 (낱알 식별)"):
        sc1, sc2 = st.columns(2)
        with sc1:
            st.button("시연① 타이레놀 (DB 자동 매칭)", on_click=apply_sample_tylenol, use_container_width=True)
        with sc2:
            st.button("시연② 흉통 금기약 (비아그라/실데나필)", on_click=apply_sample_viagra, use_container_width=True)

# ------------------------------------------
# TAB 2: 처방전 촬영 (다중 약품 동시 추출 및 검색)
# ------------------------------------------
elif selected_tab == TAB_RX:
    st.warning("🔒 **개인정보 보호 안내:** 환자 **성명·주민등록번호**는 손으로 가리거나 잘라서 촬영해 주세요. (자동 마스킹 필터 작동)")

    render_section_with_guide(
        "1. 처방전 촬영 · 업로드",
        "🔒 처방전 개인정보 가리기 가이드",
        "guide_rx_mask.png",
        "• 상단의 <b>환자 성명·주민번호</b>를 손이나 메모지로 가린 뒤 약품 목록만 선명하게 촬영해 주세요.",
        "rx_mask",
        "처방전 개인정보 가리기 예시 보기/닫기",
    )

    rx_file = render_image_input(
        "📸 처방전 촬영 또는 앨범 선택",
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

        cur_rx_id = f"{getattr(rx_file, 'file_id', rx_file.name)}_{rx_file.size}_{cur_rx_deg}"
        if cur_rx_id != st.session_state["last_rx_file_id"]:
            rx_prompt = """
            당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
            첨부된 처방전 이미지를 판독해 아래 양식대로 현장에서 3초 안에 읽히도록 짧고 명확하게 작성하세요.
            [개인정보 보호 절대 규칙] 환자의 성명, 주민등록번호, 주소, 전화번호 등 개인식별정보는 절대 읽거나 출력하지 마세요.
            이미지가 90도 또는 180도 회전되어 있더라도 글자 방향에 맞춰 인쇄된 모든 약품을 빠짐없이 읽으세요.
            불확실한 글자는 추측하지 말고 '없음'으로 적으세요.

            [추출약품목록]
            (처방전에 적힌 모든 약품의 핵심 검색어만 쉼표(,)로 구분해 한 줄로 나열. 뒤에 붙는 '프로텍트정', '장용정', '정', '캡슐', '100mg', '4mg', '200mg' 등은 반드시 제거할 것. 예: 아스피린, 플라빅스, 노바스크, 리피토, 글루코파지)

            [처방 약물 전체 목록 및 추정 기저질환]
            - 약품명 : 효능 및 추정 기저질환(질병분류기호)을 1줄로 간결하게

            [약물 부작용 및 2023년 개정 현장표준지침 활용방안]
            - 핵심위험요약 : 부작용 및 구급현장 조치사항을 1줄로 쓰고, 해당 시 끝에 대괄호로 실제 페이지 표기: [지침: 2023년 개정 현장표준지침 225p/531p 흉통·NTG금기], [지침: 2023년 개정 현장표준지침 259p/529p 급성저혈당], [지침: 2023년 개정 현장표준지침 249p/107p 뇌졸중·항응고출혈], [지침: 2023년 개정 현장표준지침 230p/236p 서맥·실신], [지침: 2023년 개정 현장표준지침 387p 중독]
            """
            with st.status("⚡ 처방전 다중 약물 스캔 중...", expanded=True) as status:
                try:
                    st.write("① 처방전 이미지 보정 · 개인정보 마스킹 필터 준비")
                    st.write("② 처방 의약품 전체 추출 및 기저질환 분석 중...")
                    res = call_gemini_safe(
                        [rx_prompt, rx_proc],
                        {"temperature": 0.1, "max_output_tokens": 900},
                    )
                    full_text = mask_sensitive_info(res.text)
                    st.write("③ 5대 고위험 약물 경고 · 식약처 DB 매칭 중...")

                    display_brief = re.sub(r"\[추출약품목록\][\s\S]*?(?=\[처방 약물)", "", full_text).strip()

                    st.session_state["rx_analysis"] = display_brief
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

                    status.update(label="✅ 처방전 분석 완료!", state="complete", expanded=False)
                    st.rerun()
                except Exception as e:
                    status.update(label="❌ 처방전 자동 분석 오류", state="error", expanded=True)
                    st.error(f"처방전 자동 분석 오류: {e}")

        render_rotation_controls("rx_rotate_deg", "last_rx_file_id", "rx")

    rx_raw_input = mask_sensitive_info(st.session_state.get("rx_drug_list", "")).strip()
    rx_drugs = []
    if rx_raw_input:
        for d_part in rx_raw_input.split(","):
            d_clean = d_part.strip()
            if d_clean and d_clean not in rx_drugs:
                rx_drugs.append(d_clean)

    rx_db_map = {}
    all_rx_db_items = []
    for d_kw in rx_drugs:
        matched_items = search_local_drug_by_name(d_kw)
        rx_db_map[d_kw] = matched_items
        all_rx_db_items.extend(matched_items)

    if rx_drugs:
        st.divider()
        render_redflag_alerts(rx_drugs, all_rx_db_items, is_single_pill_tab=False, prefix="rx_rf")

    if st.session_state["rx_analysis"]:
        st.subheader("🩺 AI 현장 브리핑 · 표준지침 활용")
        render_structured_briefing(st.session_state["rx_analysis"], prefix="rx")

    st.divider()
    st.subheader("2. 🏛️ 식약처(MFDS) 다중 약품 조회")
    st.text_input(
        "인식된 약품 목록 (쉼표 ',' 로 구분하여 여러 약 동시 검색 / 직접 수정 가능)",
        key="rx_drug_list",
        placeholder="예: 아스피린, 플라빅스, 노바스크, 리피토, 글루코파지",
    )

    if rx_drugs:
        st.caption(f"🔎 총 **{len(rx_drugs)}개** 약품 조회 가능 (눌러서 펼치기): {', '.join(rx_drugs)}")
        for idx, drug_kw in enumerate(rx_drugs, start=1):
            items = rx_db_map.get(drug_kw, [])
            header_badge = f"✅ {len(items)}건 매칭" if items else "⚠️ 미매칭"
            with st.expander(f"{idx}. {drug_kw} ({header_badge})", expanded=False):
                if items:
                    render_mfds_cards(items)
                else:
                    st.caption(f"식약처 낱알 DB에서 '{drug_kw}' 일치 항목이 없습니다. 아래 약학정보원 버튼을 이용해 주세요.")
    else:
        st.markdown(
            "<div class='empty-guide'>📄 처방전을 촬영하거나 약품명을 쉼표(,)로 구분해 입력하면<br/>약품별 식약처 정보와 고위험 경고가 일괄 표시됩니다.</div>",
            unsafe_allow_html=True,
        )

    st.divider()
    st.subheader("3. 💊 약학정보원(KPIC) 원클릭 조회")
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

    st.divider()
    with st.expander("🧪 시연용 샘플 케이스 불러오기 (다중 처방전)"):
        st.button("시연③ 심혈관·항혈소판·당뇨 다중 처방 환자 불러오기", on_click=apply_sample_rx, use_container_width=True)

# ------------------------------------------
# TAB 3: 부록 (서브 탭: 주의 • 경고 / 증상별 현장처치)
# ------------------------------------------
else:
    st.markdown('<div id="appendix-top"></div>', unsafe_allow_html=True)
    components.html(
        """
        <script>
        (function() {
          try {
            const pDoc = window.parent.document;
            const anchor = pDoc.getElementById("appendix-top");
            if (anchor) {
              anchor.scrollIntoView({ behavior: "auto", block: "start" });
            }
            const mainEl = pDoc.querySelector("section.main") || pDoc.querySelector('[data-testid="stAppViewContainer"]');
            if (mainEl) mainEl.scrollTop = 0;
            if (pDoc.body) pDoc.body.scrollTop = 0;
            if (pDoc.documentElement) pDoc.documentElement.scrollTop = 0;
            window.parent.scrollTo(0, 0);
          } catch (e) {}
        })();
        </script>
        """,
        height=0,
    )

    sub_tab = st.radio(
        "부록 선택",
        APP_SUB_OPTIONS,
        horizontal=True,
        key="appendix_subtab",
        label_visibility="collapsed",
    )

    # 부록 ①: 주의 • 경고 (5대 고위험 약물)
    if sub_tab == APP_SUB_WARNING:
        st.subheader("⚠️ 부록) 고위험 약물 주의 • 경고")
        st.caption("기본은 접힌 상태로 표시되며, 카드를 누르면 상세 기준과 각인 예시가 펼쳐집니다.")

        focus_id = st.session_state.get("appendix_focus_rule", "")
        solo_only = bool(st.session_state.get("appendix_solo_only", False))

        if focus_id and solo_only:
            c_msg, c_clr = st.columns([2.6, 1.4])
            with c_msg:
                st.success("🎯 선택한 약물 · 지침 항목 1개만 펼쳐져 있습니다.")
            with c_clr:
                st.button("📋 전체 5종 보기", on_click=clear_appendix_focus, use_container_width=True)

        app_query = st.text_input(
            "🔎 주의 • 경고 내 약품명 · 성분 · 증상 키워드 검색",
            key="appendix_search_query",
            placeholder="예: 실데나필, 아스피린, 저혈당, 서맥, 졸피뎀",
        ).strip().lower()

        if app_query and solo_only:
            st.session_state["appendix_solo_only"] = False
            solo_only = False

        matched_rules = []
        for r in REDFLAG_RULES:
            if focus_id and solo_only:
                if r["id"] == focus_id:
                    matched_rules.append(r)
                continue

            if not app_query:
                matched_rules.append(r)
            else:
                searchable = " ".join([
                    r["title"],
                    r["warning"],
                    r["guideline"],
                    r.get("sample_imprint", ""),
                    " ".join(r["keywords"]),
                ]).lower()
                if app_query in searchable:
                    matched_rules.append(r)

        if focus_id and not solo_only and matched_rules:
            matched_rules.sort(key=lambda x: 0 if x["id"] == focus_id else 1)

        if not matched_rules:
            st.warning(f"'{app_query}'에 해당하는 주의 • 경고 항목이 없습니다.")
        else:
            for idx, r in enumerate(matched_rules, start=1):
                is_focused = (r["id"] == focus_id)
                should_expand = True if (is_focused or bool(app_query)) else False
                sev_cls = f"sev-{r.get('severity', 'danger')}"

                st.markdown(
                    f"""
                    <div class="med-card {sev_cls}">
                      <div class="med-card-title">{idx}. {r['title']}</div>
                      <div class="med-card-body" style="margin-top: 4px;">{r['warning']}</div>
                    </div>
                    """,
                    unsafe_allow_html=True,
                )

                with st.expander("📖 상세 지침 · 대표 각인 · 키워드 보기", expanded=should_expand):
                    kw_badges = " ".join([
                        f"<span style='display:inline-block; background-color:rgba(37,99,235,0.14); color:#60A5FA; "
                        f"border:1px solid rgba(96,165,250,0.35); border-radius:6px; padding:2px 8px; "
                        f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>{html.escape(kw)}</span>"
                        for kw in r["keywords"]
                    ])
                    excl_html = ""
                    if r.get("exclude"):
                        excl_txt = ", ".join(r["exclude"])
                        excl_html = (
                            f"<div style='opacity:0.78; font-size:12px; margin-top:6px;'>"
                            f"※ 오탐 방지 제외 품목: {html.escape(excl_txt)}</div>"
                        )

                    st.markdown(f"**📖 근거 지침:** {r['guideline']}")
                    st.markdown(f"**💊 대표 각인 예시:** {html.escape(r.get('sample_imprint', '-'))}")
                    st.markdown("**등록된 성분 · 제품명 · 약효분류 키워드:**")
                    st.markdown(kw_badges, unsafe_allow_html=True)
                    if excl_html:
                        st.markdown(excl_html, unsafe_allow_html=True)

    # 부록 ②: 증상별 현장처치 (수액 · 산소 · 지혈 · 저혈당 · 흉통 · 경련 · 중독)
    else:
        st.subheader("🚑 부록) 증상별 현장처치 퀵가이드")
        st.caption("기본은 접힌 상태로 표시되며, 항목을 누르면 세부 현장처치 단계와 지침이 펼쳐집니다.")

        tx_query = st.text_input(
            "🔎 증상 · 처치 키워드 검색",
            key="appendix_tx_search",
            placeholder="예: 저혈압, 수액, 산소, 지혈, 저혈당, 경련, 중독",
        ).strip().lower()

        matched_tx = []
        for t in SYMPTOM_TREATMENTS:
            if not tx_query:
                matched_tx.append(t)
            else:
                searchable = " ".join([
                    t["title"],
                    t["criteria"],
                    t["guideline"],
                    " ".join(t["actions"]),
                    " ".join(t["tags"]),
                ]).lower()
                if tx_query in searchable:
                    matched_tx.append(t)

        if not matched_tx:
            st.warning(f"'{tx_query}'에 해당하는 현장처치 항목이 없습니다.")
        else:
            for idx, t in enumerate(matched_tx, start=1):
                sev_cls = f"sev-{t.get('severity', 'info')}"
                st.markdown(
                    f"""
                    <div class="med-card {sev_cls}">
                      <div class="med-card-title">{idx}. {t['title']}</div>
                      <div class="med-card-body" style="margin-top: 4px;">🎯 판단 기준 : {html.escape(t['criteria'])}</div>
                    </div>
                    """,
                    unsafe_allow_html=True,
                )

                with st.expander("🚑 세부 현장처치 · 근거 지침 보기", expanded=bool(tx_query)):
                    for act in t["actions"]:
                        st.markdown(f"• {act}")
                    st.markdown(f"**📖 {t['guideline']}**")
                    tags_html = " ".join([
                        f"<span style='display:inline-block; background-color:rgba(37,99,235,0.14); color:#60A5FA; "
                        f"border:1px solid rgba(96,165,250,0.35); border-radius:6px; padding:2px 8px; "
                        f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>#{html.escape(tg)}</span>"
                        for tg in t["tags"]
                    ])
                    st.markdown(tags_html, unsafe_allow_html=True)
