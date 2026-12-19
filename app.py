import os
import time
import logging
import gzip
import json
import re
import html
import io
import inspect
import hashlib
import urllib.parse
import streamlit as st
import streamlit.components.v1 as components
from PIL import Image, ImageOps, ImageEnhance, ImageDraw, ImageFilter
from google import genai

st.set_page_config(page_title="119 약물스캔", page_icon="🚑", layout="centered")

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
logger = logging.getLogger("119copilot.timing")
APP_VERSION = "v1.4-T"
RESULT_DISCLAIMER = "본 결과는 참고용입니다. 최종 확인은 의약품 포장·처방전·성분 표기로 하세요."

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
        padding-top: 3.0rem !important;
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

      /* 6. 가로 라디오 버튼 -> 세그먼트 컨트롤 */
      div[role="radiogroup"][aria-orientation="horizontal"] {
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
      div[role="radiogroup"][aria-orientation="horizontal"] > label > div:first-child {
        display: none !important;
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

      /* 7. 상단 슬림 내비게이션 바 (v1.4: '🏠 처음으로' + 통합 4탭 1개 바) */
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) {
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        gap: 6px !important;
        margin-bottom: 8px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child {
        flex: 0 0 114px !important;
        width: 114px !important;
        min-width: 114px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child [data-testid="stElementContainer"]:has(.slim-nav-anchor),
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div:has(> .slim-nav-anchor) {
        display: none !important;
        margin: 0 !important;
        padding: 0 !important;
        height: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div.stButton > button {
        min-height: 42px !important;
        height: 42px !important;
        padding: 0 8px !important;
        font-size: 13px !important;
        white-space: nowrap !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child {
        flex: 1 1 auto !important;
        width: auto !important;
        min-width: 0 !important;
      }
      /* 통합 4탭: 데스크톱은 한 줄, 좁은 모바일 화면은 2×2 로 깔끔하게 줄바꿈 (글자 '...' 잘림 없음) */
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] {
        flex-direction: row !important;
        flex-wrap: wrap !important;
        gap: 4px !important;
        padding: 3px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
        flex: 1 1 0 !important;
        min-width: 0 !important;
        padding: 7px 4px !important;
        white-space: nowrap !important;
        font-size: 13px !important;
        line-height: 1.2 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label p {
        white-space: nowrap !important;
        overflow: visible !important;
        text-overflow: clip !important;
        font-size: inherit !important;
      }
      @media (max-width: 480px) {
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child {
          flex: 0 0 110px !important;
          width: 110px !important;
          min-width: 110px !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div.stButton > button {
          min-height: 40px !important;
          height: 40px !important;
          padding: 0 6px !important;
          font-size: 12.5px !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
          flex: 1 1 calc(50% - 4px) !important;
          font-size: 12.5px !important;
          padding: 6px 4px !important;
        }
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

      /* 13. 오프라인 모드 토글 행 · 경량 도움말 (v1.4) */
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) {
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        gap: 6px !important;
        margin: 2px 0 6px 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child {
        flex: 0 0 40px !important;
        width: 40px !important;
        min-width: 40px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child [data-testid="stElementContainer"]:has(.offline-toggle-anchor),
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child div:has(> .slim-nav-anchor),
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child div:has(> .offline-toggle-anchor) {
        display: none !important;
        margin: 0 !important;
        padding: 0 !important;
        height: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:last-child {
        flex: 1 1 auto !important;
        width: auto !important;
        min-width: 0 !important;
      }
      .offline-toggle-anchor {
        display: none !important;
      }
      .offline-toggle-label {
        font-size: 13.5px !important;
        font-weight: 700 !important;
        line-height: 1.35 !important;
      }
      /* 경량 <details> 도움말 (st.markdown help 미지원 환경용 · rerun 없음) */
      details.lite-help {
        flex: 0 0 auto;
        margin-top: 2px;
      }
      details.lite-help > summary {
        list-style: none;
        cursor: pointer;
        display: inline-flex;
        align-items: center;
        justify-content: center;
        width: 18px;
        height: 18px;
        border-radius: 999px;
        border: 1px solid rgba(148, 163, 184, 0.6);
        font-size: 11px;
        font-weight: 800;
        opacity: 0.85;
      }
      details.lite-help > summary::-webkit-details-marker { display: none; }
      details.lite-help > summary::marker { content: ""; }
      details.lite-help > .lite-help-body {
        margin-top: 4px;
        padding: 8px 10px;
        border-radius: 8px;
        background: rgba(128, 128, 128, 0.12);
        font-size: 12.5px;
        line-height: 1.5;
        white-space: pre-line;
      }

      /* 14. 통일된 3단계 경고 · 부록 카드 (라이트: 파스텔 / 다크: 눈부심 없는 딥 틴트) */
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

      /* 위험 (빨강) */
      .sev-danger {
        background-color: #FEF2F2;
        border: 1px solid rgba(220, 38, 38, 0.24);
        border-left: 6px solid #DC2626;
      }
      .sev-danger .med-card-title { color: #B91C1C; }
      .sev-danger .med-card-body { color: #7F1D1D; }
      .sev-danger .med-card-guide { color: #7F1D1D; }
      .sev-danger .med-card-badge { background-color: #DC2626; }

      /* 주의 (주황) */
      .sev-warning {
        background-color: #FFFBEB;
        border: 1px solid rgba(217, 119, 6, 0.28);
        border-left: 6px solid #D97706;
      }
      .sev-warning .med-card-title { color: #B45309; }
      .sev-warning .med-card-body { color: #78350F; }
      .sev-warning .med-card-guide { color: #78350F; }
      .sev-warning .med-card-badge { background-color: #D97706; }

      /* 기본 처치 · 감별 (네이비/블루) */
      .sev-info {
        background-color: #EFF6FF;
        border: 1px solid rgba(37, 99, 235, 0.24);
        border-left: 6px solid #2563EB;
      }
      .sev-info .med-card-title { color: #1D4ED8; }
      .sev-info .med-card-body { color: #1E3A8A; }
      .sev-info .med-card-guide { color: #1E3A8A; }
      .sev-info .med-card-badge { background-color: #2563EB; }

      /* 다크모드 자동 눈부심 완화 */
      @media (prefers-color-scheme: dark) {
        .sev-danger {
          background-color: rgba(220, 38, 38, 0.14);
          border-color: rgba(248, 113, 113, 0.28);
          border-left-color: #EF4444;
        }
        .sev-danger .med-card-title { color: #FCA5A5; }
        .sev-danger .med-card-body { color: #FEE2E2; }
        .sev-danger .med-card-guide { color: #FECACA; }

        .sev-warning {
          background-color: rgba(217, 119, 6, 0.15);
          border-color: rgba(251, 191, 36, 0.28);
          border-left-color: #F59E0B;
        }
        .sev-warning .med-card-title { color: #FCD34D; }
        .sev-warning .med-card-body { color: #FEF3C7; }
        .sev-warning .med-card-guide { color: #FDE68A; }

        .sev-info {
          background-color: rgba(37, 99, 235, 0.15);
          border-color: rgba(96, 165, 250, 0.28);
          border-left-color: #3B82F6;
        }
        .sev-info .med-card-title { color: #93C5FD; }
        .sev-info .med-card-body { color: #DBEAFE; }
        .sev-info .med-card-guide { color: #BFDBFE; }
      }

      /* 15. 결과 확신도 배지 · 고정 고지문 (라이트/다크 모두 가독) */
      .conf-badge {
        display: inline-block;
        padding: 9px 15px;
        border-radius: 12px;
        font-size: 15px;
        font-weight: 800;
        line-height: 1.35;
        letter-spacing: -0.01em;
        margin: 2px 0;
        box-shadow: 0 2px 8px rgba(0, 0, 0, 0.06);
      }
      .conf-green {
        background: rgba(16, 185, 129, 0.14);
        color: #047857;
        border: 1.5px solid rgba(16, 185, 129, 0.45);
      }
      .conf-amber {
        background: rgba(245, 158, 11, 0.16);
        color: #B45309;
        border: 1.5px solid rgba(217, 119, 6, 0.50);
      }
      .conf-red {
        background: rgba(220, 38, 38, 0.12);
        color: #B91C1C;
        border: 1.5px solid rgba(220, 38, 38, 0.45);
      }
      .result-disclaimer {
        font-size: 11.5px;
        line-height: 1.5;
        opacity: 0.72;
        margin: 2px 0;
      }
      @media (prefers-color-scheme: dark) {
        .conf-green {
          background: rgba(16, 185, 129, 0.18);
          color: #6EE7B7;
          border-color: rgba(52, 211, 153, 0.55);
        }
        .conf-amber {
          background: rgba(245, 158, 11, 0.18);
          color: #FCD34D;
          border-color: rgba(251, 191, 36, 0.55);
        }
        .conf-red {
          background: rgba(220, 38, 38, 0.20);
          color: #FCA5A5;
          border-color: rgba(248, 113, 113, 0.55);
        }
      }
      /* 16. 외형 조건 선택 카드 칩 박스 좌우 정렬 + 선택 칩 강조 */
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stElementContainer"]:has(.visual-cond-anchor) {
    display: none !important;
    margin: 0 !important;
    padding: 0 !important;
    height: 0 !important;
  }
  .visual-cond-anchor {
    display: none !important;
  }
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"],
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] {
    width: 100% !important;
    display: flex !important;
    flex-wrap: wrap !important;
    gap: 6px !important;
    padding: 8px 10px !important;
    border-radius: 10px !important;
    box-sizing: border-box !important;
  }
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button,
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button {
    border-radius: 999px !important;
    font-size: 13px !important;
    font-weight: 600 !important;
    padding: 4px 12px !important;
    transition: all 0.14s ease !important;
  }
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button[aria-checked="true"],
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button[aria-pressed="true"],
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[aria-checked="true"],
  div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[aria-pressed="true"] {
    background: #2563EB !important;
    border-color: #3B82F6 !important;
    color: #FFFFFF !important;
    font-weight: 800 !important;
    box-shadow: 0 2px 6px rgba(37, 99, 235, 0.32) !important;
  }

      /* 17. AI 사진 판독 결과 카드 — 💊 낱알 1정 · 📦 다중 스캔 · 📄 처방전 공통 모양 (v1.4-T) */
  .ai-read-card {
    border: 1px solid rgba(37, 99, 235, 0.26);
    border-left: 6px solid #2563EB;
    background: #EFF6FF;
    border-radius: 12px;
    padding: 11px 14px 9px 14px;
    margin: 4px 0 10px 0;
  }
  .ai-read-head {
    display: flex !important;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    flex-wrap: wrap;
    margin-bottom: 7px;
  }
  .ai-read-title {
    font-size: 15px;
    font-weight: 800;
    color: #1D4ED8;
    letter-spacing: -0.01em;
  }
  .conf-badge.ai-read-badge {
    font-size: 12.5px !important;
    padding: 4px 10px !important;
    border-radius: 999px !important;
    box-shadow: none !important;
    margin: 0 !important;
  }
  .ai-read-row {
    display: flex !important;
    gap: 8px;
    font-size: 13.5px;
    line-height: 1.55;
    padding: 1.5px 0;
  }
  .ai-read-key {
    flex: 0 0 84px;
    font-weight: 800;
    color: #1E3A8A;
    opacity: 0.92;
  }
  .ai-read-val {
    flex: 1 1 auto;
    color: #1E3A8A;
    font-weight: 600;
    word-break: break-word;
  }
  .ai-read-meta {
    font-size: 11.8px;
    font-weight: 600;
    color: #1E3A8A;
    opacity: 0.72;
    margin-top: 6px;
  }
  @media (prefers-color-scheme: dark) {
    .ai-read-card {
      background: rgba(37, 99, 235, 0.15);
      border-color: rgba(96, 165, 250, 0.28);
      border-left-color: #3B82F6;
    }
    .ai-read-title { color: #93C5FD; }
    .ai-read-key, .ai-read-val, .ai-read-meta { color: #DBEAFE; }
  }

  /* 18. 📦 다중 스캔 — 감지 알약 선택 버튼 가로 2열 컴팩트 그리드 (v1.4-T-1219) */
  div[data-testid="stVerticalBlock"].st-key-pill-grid-2col,
  .st-key-pill-grid-2col > div[data-testid="stVerticalBlock"],
  .st-key-pill-grid-2col > div[data-testid="stVerticalBlockBorderWrapper"] > div[data-testid="stVerticalBlock"] {
    display: grid !important;
    grid-template-columns: repeat(2, minmax(0, 1fr)) !important;
    grid-auto-flow: row !important;
    gap: 8px !important;
    align-items: stretch !important;
  }
  div[data-testid="stVerticalBlock"].st-key-pill-grid-2col > div[data-testid="stElementContainer"],
  .st-key-pill-grid-2col > div[data-testid="stVerticalBlock"] > div[data-testid="stElementContainer"],
  .st-key-pill-grid-2col > div[data-testid="stVerticalBlockBorderWrapper"] > div[data-testid="stVerticalBlock"] > div[data-testid="stElementContainer"] {
    min-width: 0 !important;
    width: 100% !important;
    margin: 0 !important;
  }
  .st-key-pill-grid-2col div.stButton,
  .st-key-pill-grid-2col div.stButton > button {
    width: 100% !important;
  }
  .st-key-pill-grid-2col div.stButton > button {
    min-height: 40px !important;
    padding: 6px 8px !important;
    border-radius: 10px !important;
    font-size: 13px !important;
    font-weight: 700 !important;
    white-space: nowrap !important;
    overflow: hidden !important;
  }
  .st-key-pill-grid-2col div.stButton > button p {
    font-size: 13px !important;
    font-weight: 700 !important;
    white-space: nowrap !important;
    overflow: hidden !important;
    text-overflow: ellipsis !important;
    margin: 0 !important;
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
        btn.innerHTML = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 19V5"/><path d="m5 12 7-7 7 7"/></svg>';
        btn.title = "맨 위로 이동";
        btn.setAttribute("aria-label", "맨 위로 이동");

        Object.assign(btn.style, {
          position: "fixed",
          right: "18px",
          bottom: "26px",
          width: "44px",
          height: "44px",
          borderRadius: "50%",
          border: "1px solid rgba(255, 255, 255, 0.18)",
          backgroundColor: "rgba(24, 24, 28, 0.86)",
          color: "#F8FAFC",
          display: "flex",
          alignItems: "center",
          justifyContent: "center",
          boxShadow: "0 8px 22px rgba(0, 0, 0, 0.38)",
          cursor: "pointer",
          zIndex: "999999",
          backdropFilter: "blur(10px)",
          WebkitBackdropFilter: "blur(10px)",
          transition: "transform 0.15s ease, background-color 0.2s ease, border-color 0.2s ease",
        });

        btn.addEventListener("mouseenter", function() {
          btn.style.transform = "translateY(-2px) scale(1.05)";
          btn.style.backgroundColor = "rgba(220, 38, 38, 0.92)";
          btn.style.borderColor = "rgba(255, 255, 255, 0.32)";
        });
        btn.addEventListener("mouseleave", function() {
          btn.style.transform = "translateY(0) scale(1)";
          btn.style.backgroundColor = "rgba(24, 24, 28, 0.86)";
          btn.style.borderColor = "rgba(255, 255, 255, 0.18)";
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

          const targets = [
            pDoc.querySelector('[data-testid="stMain"]'),
            pDoc.querySelector('[data-testid="stAppViewContainer"]'),
            pDoc.documentElement,
            pDoc.body,
          ];
          for (let i = 0; i < targets.length; i++) {
            const t = targets[i];
            if (t) {
              try {
                t.scrollTo({ top: 0, left: 0, behavior: "smooth" });
              } catch (err) {
                t.scrollTop = 0;
              }
            }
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

# 탭 및 스캔 모드 상수 (내부 상태값 — v1.4부터 상단 내비게이션은 NAV_OPTIONS 하나로 통합)
TAB_PILL = "💊 1. 낱알"
TAB_RX = "📄 2. 처방전"
TAB_APPENDIX = "📚 3. 부록"

# v1.4: 상단 통합 내비게이션 1개 바(4항목). active_tab · pill_scan_target 상태와 항상 동기화한다.
NAV_SINGLE = "💊 낱알 1정"
# v1.4: 약포지 비닐뿐 아니라 바닥에 흩어진 여러 알약도 한 번에 찍어 다중 검색하는 모드라 '다중 스캔'으로 표기
NAV_POUCH = "📦 다중 스캔"
NAV_RX = "📄 처방전"
NAV_APPENDIX = "📚 부록"
NAV_OPTIONS = [NAV_SINGLE, NAV_POUCH, NAV_RX, NAV_APPENDIX]

APP_SUB_WARNING = "⚠️ 주의 • 경고"
APP_SUB_TREATMENT = "🚑 증상별 현장처치"
APP_SUB_TEST_GUIDE = "🧪 테스트 · 특징 안내"
APP_SUB_OPTIONS = [APP_SUB_WARNING, APP_SUB_TREATMENT, APP_SUB_TEST_GUIDE]

MODE_SINGLE_PILL = "SINGLE"
MODE_POUCH_PILL = "POUCH"

# 🔒 개인정보 가림(마스킹) 모드 — AI 전송 전 결정적 픽셀 처리
PRIVACY_MASK_MODE_BLACK = "검정 채우기"
PRIVACY_MASK_MODE_BLUR = "흐림(블러)"
PRIVACY_MASK_MODES = [PRIVACY_MASK_MODE_BLACK, PRIVACY_MASK_MODE_BLUR]
PRIVACY_MASK_DEFAULT_PCT = 20            # 처방전 · 약포지 기본값 (환자 정보가 있을 수 있음)
PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL = 0  # 낱알 1정 기본값 (알약 사진에는 개인정보 없음 · v1.3)

# v1.3: AI 판독 자동 재판독 — 사용자 스위치 없이 앱이 확신도를 보고 결정한다.
#       1차 판독이 확신하면 1회로 끝내고, 확신이 낮을 때만 2회 더 판독해 다수결로 확정한다.
#       (비용·시간 보호: 고확신 사진은 1회 호출 그대로, 저확신 사진만 최대 3회 호출)
AI_REREAD_LOW_CONFIDENCE = True
AI_REREAD_EXTRA_COUNT = 2
AI_MULTI_VOTE_COUNT = 1 + AI_REREAD_EXTRA_COUNT  # 최대 3회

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

# v1.3: 분할선은 '없음(홈 없음 확인)'과 '모름(확인 불가)'을 구분하고,
#      필터가 아니라 정렬 가점/감점에만 쓴다. 색·모양·제형도 모름 계열 값은 필터하지 않는다.
LINE_NONE = "없음"
LINE_UNKNOWN = "모름"
LINE_OPTIONS = ["없음", "+형", "-형", "기타", "모름"]
UNKNOWN_STATE_LABELS = {
    "", "모름", "모름(확인 안 함)", "확인 안 함", "확인안함", "확인불가", "확인 불가",
    "미상", "불확실", "판단불가", "unknown", "none", "null", "-", "미선택",
    "선택 안 함", "선택안함", "전체(미선택)",
}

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

def get_pill_db_baseline_date():
    """식약처 낱알 DB 기준일을 메타데이터 파일 → gz 파일 갱신 시각 순으로 확인한다. 모르면 '확인 불가'."""
    db_path = os.path.join(BASE_DIR, "pills_db.json.gz")
    meta_path = os.path.join(BASE_DIR, "pills_db_meta.json")
    try:
        if os.path.exists(meta_path):
            with open(meta_path, "r", encoding="utf-8") as mf:
                meta = json.load(mf)
            if isinstance(meta, dict):
                for k in ["baseline_date", "updated_at", "updated", "date", "as_of"]:
                    val = str(meta.get(k) or "").strip()
                    if val:
                        m = re.search(r"\d{4}-\d{2}-\d{2}", val)
                        return m.group(0) if m else val
    except Exception:
        pass
    try:
        if os.path.exists(db_path):
            return time.strftime("%Y-%m-%d", time.localtime(os.path.getmtime(db_path)))
    except Exception:
        pass
    return "확인 불가"

PILL_DB_BASELINE_DATE = get_pill_db_baseline_date()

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
    ("pouch_uploader_ver", 0),
    ("rx_uploader_ver", 0),
    ("pill_result_page", 1),
    ("pill_offline_mode", False),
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
    ("pill_color2", None),
    ("pill_shape", None),
    ("pill_form", None),
    ("pill_line", None),
    ("prev_pill_sig", None),
    ("auto_fill_kpic_from_mfds", False),
    ("last_rx_file_id", ""),
    ("rx_rotate_deg", 0),
    ("rx_analysis", ""),
    ("rx_drug_list", ""),
    # v1.4-T: 세 탭이 같은 모양으로 쓰는 'AI 사진 판독 결과' 기록 (없으면 None)
    ("pill_ai_read", None),
    ("pouch_ai_read", None),
    ("rx_ai_read", None),
    ("pill_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL),
    ("pill_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("pouch_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT),
    ("pouch_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("rx_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT),
    ("rx_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("appendix_focus_rule", ""),
    ("appendix_solo_only", False),
    ("scroll_top_on_next_render", False),
]:
    if key not in st.session_state:
        st.session_state[key] = default

# v1.4: 통합 내비 선택값을 기존 탭(active_tab) · 스캔 모드(pill_scan_target) 상태에서 계산한다.
def _nav_from_state() -> str:
    tab = st.session_state.get("active_tab", TAB_PILL)
    if tab == TAB_RX:
        return NAV_RX
    if tab == TAB_APPENDIX:
        return NAV_APPENDIX
    return NAV_POUCH if st.session_state.get("pill_scan_target", MODE_SINGLE_PILL) == MODE_POUCH_PILL else NAV_SINGLE

def sync_nav_state():
    st.session_state["nav_selected"] = _nav_from_state()

if st.session_state.get("nav_selected") not in NAV_OPTIONS:
    sync_nav_state()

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
    sync_nav_state()
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

def enter_tab(tab_name: str):
    st.session_state["current_view"] = "APP"
    st.session_state["active_tab"] = tab_name
    if tab_name == TAB_APPENDIX:
        st.session_state["appendix_solo_only"] = False
    sync_nav_state()
    st.session_state["scroll_top_on_next_render"] = True

def jump_to_appendix(rule_id: str):
    st.session_state["current_view"] = "APP"
    st.session_state["appendix_subtab"] = APP_SUB_WARNING
    st.session_state["appendix_focus_rule"] = rule_id
    st.session_state["appendix_solo_only"] = bool(rule_id)
    st.session_state["appendix_search_query"] = ""
    st.session_state["active_tab"] = TAB_APPENDIX
    sync_nav_state()
    st.session_state["scroll_top_on_next_render"] = True

def clear_appendix_focus():
    st.session_state["appendix_focus_rule"] = ""
    st.session_state["appendix_solo_only"] = False

# v1.4: 섹션 제목 옆의 가벼운 원형 (?) 도움말 — 서버 rerun·이미지 펼침 없이 핵심 안내 문구만 표시
def _supports_markdown_help() -> bool:
    try:
        return "help" in inspect.signature(st.markdown).parameters
    except Exception:
        return False

MD_HELP_SUPPORTED = _supports_markdown_help()

def render_section_help(heading_text: str, help_md: str):
    """섹션 제목 옆에 작은 원형 (?) 도움말만 가볍게 표시한다.

    - st.button("?") + st.rerun() + 큰 이미지 카드 펼침 방식을 쓰지 않는다.
    - Streamlit 1.45+ 의 st.markdown(help=...) 네이티브 (?) 툴팁을 사용하고,
      지원하지 않는 환경에서는 rerun 없는 <details> 경량 도움말로 같은 문구를 보여준다.
    """
    title = html.escape(heading_text)
    if MD_HELP_SUPPORTED:
        st.markdown(
            f"<div style='font-size: 1.25rem; font-weight: 800; line-height: 1.3; margin: 0;'>{title}</div>",
            unsafe_allow_html=True,
            help=help_md,
        )
        return
    esc_help = html.escape(help_md).replace("\n", "<br/>")
    st.markdown(
        "<div style='display: flex; align-items: flex-start; gap: 6px;'>"
        f"<span style='font-size: 1.25rem; font-weight: 800; line-height: 1.3;'>{title}</span>"
        f"<details class='lite-help'><summary>?</summary><div class='lite-help-body'>{esc_help}</div></details>"
        "</div>",
        unsafe_allow_html=True,
    )

# 고위험 레드플래그 경고창 렌더러 (다크모드 눈부심 완화 적용)
def render_redflag_alerts(drug_names: list, db_items: list, is_single_pill_tab: bool = False, prefix: str = "rf", skip_rule_ids: set = None):
    clean_names = [d.strip().lower() for d in drug_names if d and d.strip()]

    if is_single_pill_tab:
        if clean_names:
            item_texts = clean_names
        else:
            if not db_items:
                return set()
            item_texts = []
            for it in db_items[:300]:
                txt = f"{it.get('ITEM_NAME') or ''} {it.get('CLASS_NAME') or ''}".strip().lower()
                if txt:
                    item_texts.append(txt)
            if len(db_items) > 3:
                st.caption(f"ℹ️ 동일 각인이 {len(db_items)}건이라 약 이름·분류까지 함께 대조해 경고를 판정했습니다. 뒷면 각인이나 외형 조건을 추가하면 더 정확해집니다.")
    else:
        item_texts = list(clean_names)
        for it in db_items:
            txt = f"{it.get('ITEM_NAME') or ''} {it.get('CLASS_NAME') or ''}".strip().lower()
            if txt:
                item_texts.append(txt)

    if not any(t.strip() for t in item_texts):
        return set()

    triggered = []
    for rule in REDFLAG_RULES:
        excludes = rule.get("exclude", [])
        for txt in item_texts:
            if any(ex in txt for ex in excludes):
                continue
            if any(kw in txt for kw in rule["keywords"]):
                triggered.append(rule)
                break

    # 이미 같은 화면에서 렌더링된 규칙 ID는 중복 표시하지 않음
    skip_ids = set(skip_rule_ids or set())
    if skip_ids:
        triggered = [r for r in triggered if r.get("id") not in skip_ids]

    if not triggered:
        return set()

    st.subheader("⚠️ 현장 필독 경고")
    st.caption("식약처 DB · 2023 개정 현장표준지침 기준 고위험 약물 경고입니다. 같은 규칙은 아래 AI 현장 브리핑에서 중복 표시하지 않습니다.")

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
    return {r["id"] for r in triggered}

# AI 현장 브리핑 카드 렌더러
def render_structured_briefing(raw_text: str, prefix: str = "brief", skip_rule_ids: set = None):
    """AI 브리핑을 섹션별 카드로 렌더링한다.

    - skip_rule_ids: 이미 레드플래그 카드로 표시된 규칙 ID. 해당 규칙의 불렛은 브리핑에서 통째로 생략(중복 방지).
    - 부록 바로가기 버튼은 한 화면에서 같은 규칙당 1개만 렌더링(브리핑 내 중복 버튼 제거).
    """
    if not raw_text:
        return

    skip_ids = set(skip_rule_ids or set())
    emitted_rule_ids = set()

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
        rendered_bullets = []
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

            target_rule_id = match_guideline_rule_id(guide_badge) if guide_badge else ""

            # 이미 레드플래그 카드로 표시된 규칙 ID는 브리핑에서 불렛 전체를 생략
            if target_rule_id and target_rule_id in skip_ids:
                continue

            escaped_b = html.escape(b)
            escaped_b = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", escaped_b)
            if ":" in escaped_b and "<strong>" not in escaped_b:
                head, rest = escaped_b.split(":", 1)
                if len(head.strip()) <= 28:
                    escaped_b = f"<strong>{head.strip()}</strong> : {rest.strip()}"

            if escaped_b or guide_badge:
                rendered_bullets.append((b_idx, escaped_b, guide_badge, target_rule_id))

        # 생략 후 남은 불렛이 없는 섹션은 빈 카드를 만들지 않고 통째로 건너뜀
        if not rendered_bullets:
            continue

        with st.container(border=True):
            if sec_title:
                st.markdown(f"#### 📌 {sec_title}")
            for b_idx, escaped_b, guide_badge, target_rule_id in rendered_bullets:
                if escaped_b:
                    st.markdown(
                        f"<div style='font-size: 15px; line-height: 1.65; margin-bottom: 6px;'>• {escaped_b}</div>",
                        unsafe_allow_html=True,
                    )

                if guide_badge:
                    if target_rule_id and target_rule_id not in emitted_rule_ids:
                        emitted_rule_ids.add(target_rule_id)
                        st.button(
                            f"📖 {guide_badge}  ▸ 부록 바로가기",
                            key=f"{prefix}_guide_btn_{sec_idx}_{b_idx}",
                            on_click=jump_to_appendix,
                            args=(target_rule_id,),
                        )
                    else:
                        st.caption(f"📖 {guide_badge}")

# ==========================================
# 결과 화면 공통 UI — 확신도 배지 · 고정 고지문 · 입력값 요약
# ==========================================
def render_confidence_badge(level: str, text: str):
    css = {"green": "conf-green", "amber": "conf-amber", "red": "conf-red"}.get(level, "conf-red")
    st.markdown(f"<div class='conf-badge {css}'>{html.escape(text)}</div>", unsafe_allow_html=True)

def render_result_disclaimer():
    st.markdown(
        f"<div class='result-disclaimer'>ℹ️ {html.escape(RESULT_DISCLAIMER)}</div>",
        unsafe_allow_html=True,
    )

def render_result_badge_row(level: str, text: str):
    """결과 최상단용: 확신도 배지만 표시한다. 고정 고지문은 결과 맨 아래 1곳에만 둔다. (v1.4)"""
    render_confidence_badge(level, text)

# ==========================================
# AI 사진 판독 결과 카드 — 💊 낱알 1정 · 📦 다중 스캔 · 📄 처방전 공통 모양 (v1.4-T)
#   같은 카드·확신도 배지·근거·처리 시간을 세 탭에서 그대로 쓴다.
# ==========================================
def fmt_ai_sec(ms) -> str:
    """밀리초(숫자 또는 목록 합)를 '3.2초' 형태로 만든다. 값이 없으면 빈 문자열."""
    try:
        if isinstance(ms, (list, tuple)):
            total = sum(float(x) for x in ms if x is not None)
        else:
            total = float(ms)
    except (TypeError, ValueError):
        return ""
    if total <= 0:
        return ""
    return f"{total / 1000:.1f}초"


def render_ai_read_card(
    level: str,
    conf_text: str,
    rows: list,
    meta: str = "",
    raw_text: str = "",
    raw_title: str = "📄 AI가 읽은 원문 보기",
):
    """AI가 사진에서 무엇을 읽었는지 보여 주는 공통 카드.

    - 상단: '🤖 AI 사진 판독 결과' + 확신도 배지(낱알·다중·처방전 동일 위치)
    - 본문: (항목, 값) 행 목록 — 값의 줄바꿈은 <br/>로 살린다
    - 하단 meta: 재판독 횟수·처리 시간 등 1줄
    - raw_text: 접이식 안에 AI 판독 원문을 그대로 보관
    """
    css = {"green": "conf-green", "amber": "conf-amber", "red": "conf-red"}.get(level, "conf-red")

    def _esc_multiline(value) -> str:
        return html.escape(str(value)).replace("\n", "<br/>")

    rows_html = "".join(
        f"<div class='ai-read-row'><div class='ai-read-key'>{_esc_multiline(k)}</div>"
        f"<div class='ai-read-val'>{_esc_multiline(v)}</div></div>"
        for k, v in rows
        if str(v or "").strip()
    )
    meta_html = f"<div class='ai-read-meta'>{_esc_multiline(meta)}</div>" if meta else ""

    st.markdown(
        "<div class='ai-read-card'>"
        "<div class='ai-read-head'>"
        "<div class='ai-read-title'>🤖 AI 사진 판독 결과</div>"
        f"<span class='conf-badge ai-read-badge {css}'>{html.escape(conf_text)}</span>"
        "</div>"
        f"{rows_html}{meta_html}"
        "</div>",
        unsafe_allow_html=True,
    )

    if raw_text:
        with st.expander(raw_title, expanded=False):
            st.code(raw_text, language="text")


def calc_pouch_confidence(pills: list):
    """📦 다중 스캔: 분리된 알약이 식약처 DB 후보와 얼마나 맞는지로 3단계 배지를 만든다."""
    pills = pills or []
    n = len(pills)
    if n == 0:
        return "red", "⚠️ 불확실 · 알약이 감지되지 않았습니다"
    matched = sum(1 for p in pills if int(p.get("_db_matches", 0) or 0) > 0)
    if matched == n:
        return "green", f"✅ 알약 {n}개 모두 식약처 DB 후보 확인"
    if matched == 0:
        return "red", "⚠️ 불확실 · DB 일치 후보 없음 — 직접 입력으로 확인하세요"
    return "amber", f"🔍 알약 {n}개 중 {matched}개만 DB 일치 · 확인 필요"


def build_pill_ai_read_rows(ai: dict, db_total: int, is_strict: bool):
    """💊 낱알 1정: AI가 읽은 각인·외형·추정 약품 + DB 대조 근거 행을 만든다."""
    front = ai.get("front") or "없음"
    back = ai.get("back") or "없음"
    color2 = ai.get("color2") if ai.get("color2") != ai.get("color") else None
    vis = [x for x in [ai.get("color"), color2, ai.get("shape"), ai.get("form")] if x]
    line_v = ai.get("line")
    line_txt = f" · 분할선 {line_v}" if line_v and line_v != LINE_UNKNOWN else ""
    return [
        ("읽은 각인", f"앞 [{front}] · 뒤 [{back}]"),
        ("읽은 외형", (" · ".join(vis) if vis else "미상") + line_txt),
        ("추정 약품", ai.get("drug") or "없음"),
        ("DB 대조", (f"식약처 낱알 DB 정확 일치 후보 {db_total}건" if is_strict else f"식약처 낱알 DB 후보 {db_total}건")),
    ]


def build_pouch_ai_read_rows(pills: list):
    """📦 다중 스캔: AI가 분리한 알약별 각인·외형과 DB 대조 결과 행을 만든다."""
    pills = pills or []
    lines = []
    for idx, p in enumerate(pills, start=1):
        f_txt = p.get("front") or "-"
        b_txt = p.get("back") or "-"
        vis = "/".join([x for x in [p.get("color"), p.get("shape"), p.get("form")] if x]) or "외형 미상"
        lines.append(f"{idx}번 앞[{f_txt}] 뒤[{b_txt}] · {vis}")
    matched = sum(1 for p in pills if int(p.get("_db_matches", 0) or 0) > 0)
    return [
        ("읽은 알약", f"{len(pills)}개 분리\n" + "\n".join(lines)),
        ("DB 대조", f"식약처 DB 후보 확인 {matched}/{len(pills)}개"),
    ]


def build_rx_ai_read_rows(drugs: list, rx_db_map: dict):
    """📄 처방전: AI가 읽은 약품 목록과 DB 이름 일치 근거 행을 만든다."""
    drugs = drugs or []
    matched = sum(1 for d in drugs if rx_db_map.get(d))
    return [
        ("읽은 약품", f"{len(drugs)}개 · " + (" · ".join(drugs) if drugs else "없음")),
        ("DB 대조", f"식약처 DB 이름 일치 {matched}/{len(drugs)}개" if drugs else "대조할 약품명 없음"),
    ]

def calc_pill_confidence(pill_items: list, total_count: int, front_clean: str, back_clean: str):
    """식약처 낱알 DB 매칭 결과를 3단계 확신도로 판정한다.

    - green: 후보 1건 또는 추정 약품명과 DB 이름 일치 → "확정에 가까움"
    - amber: 후보 2~5건 → "후보 N건 · 확인 필요"
    - red:   후보 6건 이상 또는 각인 미입력(0건 포함) → "불확실"
    반환: (level, 배지 문구)
    """
    items = pill_items or []
    total_n = max(int(total_count or 0), len(items))
    has_imprint = bool(front_clean or back_clean)

    if not has_imprint:
        return "red", "⚠️ 불확실 · 각인 미입력 — 앞·뒤 각인을 추가하세요"
    if total_n == 0:
        return "red", "⚠️ 불확실 · 일치 후보 없음 — 각인·외형을 다시 확인하세요"

    name_matched = any(
        "추정 약품명 일치" in str(it.get("_matched_note", "")) for it in items[:20]
    )
    if total_n == 1:
        return "green", "✅ 확정에 가까움 · DB 1건 일치"
    if name_matched:
        return "green", "✅ 확정에 가까움 · 추정 약품명과 DB 이름 일치"
    if total_n <= 5:
        return "amber", f"🔍 후보 {total_n}건 · 확인 필요"
    if back_clean:
        return "red", f"⚠️ 불확실 · 후보 {total_n}건 — 각인·외형 조건을 추가하세요"
    return "red", f"⚠️ 불확실 · 후보 {total_n}건 — 뒷면 각인을 추가하세요"

def calc_rx_confidence(rx_drugs: list, rx_db_map: dict):
    """처방전 탭: 인식된 약품명의 식약처 DB 매칭 커버리지로 확신도 배지 문구를 만든다."""
    if not rx_drugs:
        return "red", "⚠️ 불확실 · 약품명이 인식되지 않았습니다"
    unmatched = [d for d in rx_drugs if not rx_db_map.get(d)]
    if unmatched:
        return "red", f"⚠️ 불확실 · DB 미매칭 약품 {len(unmatched)}개 — 약품명 철자를 확인하세요"
    if len(rx_drugs) == 1 and len(rx_db_map.get(rx_drugs[0], [])) == 1:
        return "green", "✅ 확정에 가까움 · DB 1건 일치"
    return "green", f"✅ 약품 {len(rx_drugs)}개 모두 식약처 DB와 이름 일치"

def single_chip_selector(label: str, options: list, key: str):
    if hasattr(st, "pills"):
        return st.pills(label, options, selection_mode="single", key=key)
    else:
        idx = options.index(st.session_state[key]) + 1 if st.session_state.get(key) in options else 0
        choice = st.radio(label, ["전체(미선택)"] + options, index=idx, horizontal=True)
        val = None if choice == "전체(미선택)" else choice
        st.session_state[key] = val
        return val

# v1.4: 모바일 업로드 안정화 — 위젯이 잠시 None을 반환해도(재연결·rerun 등) 같은 사진을 이어서 쓴다.
class CachedImageFile(io.BytesIO):
    """업로드된 사진 바이트를 보관했다가 UploadedFile처럼 다시 꺼내 쓰는 래퍼."""

    def __init__(self, data: bytes, name: str = "photo.jpg", file_id: str = "", mime: str = "image/jpeg"):
        super().__init__(data)
        self.name = name or "photo.jpg"
        self.type = mime or "image/jpeg"
        self.size = len(data)
        if file_id:
            self.file_id = file_id


def _image_upload_signature(upload, data: bytes) -> str:
    """같은 사진인지 구분하는 서명(파일ID 우선, 없으면 내용 해시)."""
    name = str(getattr(upload, "name", "") or "")
    fid = str(getattr(upload, "file_id", "") or "")
    if fid:
        return f"{fid}|{len(data)}|{name}"
    try:
        digest = hashlib.sha256(data).hexdigest()[:16]
    except Exception:
        digest = ""
    return f"{name}|{len(data)}|{digest}"


def _store_uploaded_image(key_prefix: str, upload, data: bytes) -> str:
    """업로드된 사진 바이트를 세션에 보관하고, 새 사진이면 회전 각도를 0으로 되돌린다."""
    cache_key = f"{key_prefix}_img_cache"
    sig = _image_upload_signature(upload, data)
    cached = st.session_state.get(cache_key)
    widget_key = st.session_state.get(f"{key_prefix}_widget_key", "")
    if not cached or cached.get("sig") != sig or cached.get("widget_key") != widget_key:
        st.session_state[cache_key] = {
            "sig": sig,
            "name": str(getattr(upload, "name", "") or "photo.jpg"),
            "file_id": str(getattr(upload, "file_id", "") or ""),
            "mime": str(getattr(upload, "type", "") or "image/jpeg"),
            "bytes": data,
            "widget_key": widget_key,
        }
        # 새 사진이면 이전 사진에 적용했던 회전 각도를 초기화
        st.session_state[f"{key_prefix}_rotate_deg"] = 0
    st.session_state[f"{key_prefix}_widget_had_file"] = True
    return sig


def _make_upload_on_change(key_prefix: str, widget_key: str):
    """업로드 위젯 값이 '사용자 조작'으로 바뀔 때만 실행되는 콜백.

    - 파일이 들어오면: 바이트를 세션에 보관
    - 사용자가 X(제거) · 사진 지우기로 비우면: 보관본도 삭제 → 정상적으로 사진이 지워진다.
    - 일시적인 rerun/재연결의 None 에서는 이 콜백이 불리지 않으므로 보관본이 유지된다.
    """
    def _on_change():
        val = st.session_state.get(widget_key)
        cache_key = f"{key_prefix}_img_cache"
        if val is None:
            st.session_state.pop(cache_key, None)
            st.session_state[f"{key_prefix}_widget_had_file"] = False
            return
        try:
            data = val.getvalue()
        except Exception:
            return
        if not data:
            return
        _store_uploaded_image(key_prefix, val, data)
    return _on_change


# 모바일 갤러리 호환성 확보 (type 확장자 제한 제거 + 초기화 카운터) + v1.4 업로드 유지 보강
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

    # v1.4: 업로더 키 버전은 pill · pouch · rx 모두 각자 보관한다.
    ver_key = f"{key_prefix}_uploader_ver"
    if ver_key not in st.session_state:
        st.session_state[ver_key] = 0
    ver = st.session_state[ver_key]

    widget_key = f"{key_prefix}_cam_{ver}" if mode == "📸 앱 내 카메라" else f"{key_prefix}_up_{ver}"
    st.session_state[f"{key_prefix}_widget_key"] = widget_key
    on_change = _make_upload_on_change(key_prefix, widget_key)

    if mode == "📸 앱 내 카메라":
        widget_file = st.camera_input(cam_label, key=widget_key, on_change=on_change)
    else:
        widget_file = st.file_uploader(upload_label, key=widget_key, on_change=on_change)

    cache_key = f"{key_prefix}_img_cache"
    cached = st.session_state.get(cache_key)

    if widget_file is not None:
        try:
            data = widget_file.getvalue()
        except Exception:
            data = b""
        if data:
            _store_uploaded_image(key_prefix, widget_file, data)
        else:
            st.session_state[f"{key_prefix}_widget_had_file"] = True
        return widget_file

    # 위젯이 None을 반환한 경우:
    #  - 사용자가 X로 지운 경우: on_change 콜백이 캐시를 이미 비웠으므로 아래 복구 조건에 걸리지 않는다.
    #  - rerun/재연결 등으로 잠깐 None이 된 경우: 보관해 둔 바이트로 같은 사진을 이어서 돌려준다.
    if (
        cached
        and cached.get("widget_key") == widget_key
        and st.session_state.get(f"{key_prefix}_widget_had_file", False)
    ):
        st.caption("📎 올린 사진을 그대로 유지하고 있습니다. (다른 사진을 올리거나 위 사진 목록에서 ✕로 지우면 바뀝니다)")
        return CachedImageFile(
            cached.get("bytes", b""),
            cached.get("name", "photo.jpg"),
            cached.get("file_id", ""),
            cached.get("mime", "image/jpeg"),
        )

    if (
        cached
        and cached.get("is_sample")
        and cached.get("bytes")
    ):
        st.caption(f"🧪 테스트 샘플 사진({cached.get('name', 'sample.jpg')})이 올라가 있습니다. 아래에서 바로 판독을 누르거나 새 사진을 올리세요.")
        if st.button("🗑️ 샘플 사진 비우기", key=f"{key_prefix}_clear_sample"):
            st.session_state.pop(cache_key, None)
            st.rerun()
        return CachedImageFile(
            cached.get("bytes", b""),
            cached.get("name", "sample.jpg"),
            cached.get("file_id", ""),
            cached.get("mime", "image/jpeg"),
        )

    # 남아 있는 다른 위젯(이전 모드·이전 버전) 또는 이미 지운 사진의 보관본은 정리
    if cached:
        st.session_state.pop(cache_key, None)
    st.session_state[f"{key_prefix}_widget_had_file"] = False
    return None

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

def normalize_visual_condition(value, options=None):
    """색·모양·제형처럼 필터로 쓰는 조건값을 정규화한다.

    None · 빈값 · '모름'/'확인 안 함' 계열은 None(= 필터하지 않음)으로 돌려준다.
    options를 주면 해당 선택지에 없는 값도 None으로 처리한다.
    """
    if value is None:
        return None
    s = str(value).strip()
    if not s:
        return None
    if s in UNKNOWN_STATE_LABELS or s.lower() in UNKNOWN_STATE_LABELS:
        return None
    if options is not None and s not in options:
        return None
    return s

def normalize_line_value(value):
    """분할선 입력값을 정규화한다. '없음(확인된 홈 없음)'과 '모름(확인 불가)'을 구분한다.

    - None/빈값 → None (미선택)
    - '없음' → LINE_NONE (홈 없음 확인)
    - '모름'/'확인 안 함' 등 → LINE_UNKNOWN (확인 불가 · 필터·감점 없음)
    - '+형' / '-형' / '기타' / '분할선있음'
    """
    if value is None:
        return None
    s = str(value).strip()
    if not s:
        return None
    low = s.lower()
    if low in {"none", "no", "x"}:
        return LINE_NONE
    if s.startswith("없음") or s.startswith("무지") or s in {"무", "민무늬", "각인없음"}:
        return LINE_NONE
    if s.startswith("모름") or s in UNKNOWN_STATE_LABELS or low in UNKNOWN_STATE_LABELS:
        return LINE_UNKNOWN
    if s in {"+형", "+", "십자", "십자분할선", "(+)형", "십자홈"}:
        return "+형"
    if s in {"-형", "-", "/", "일자", "일자분할선", "(-)형", "가로분할선", "세로분할선"}:
        return "-형"
    if s == "기타":
        return "기타"
    if s == "분할선있음":
        return "분할선있음"
    if "+" in s:
        return "+형"
    if "-" in s:
        return "-형"
    return LINE_UNKNOWN

def normalize_imprint_inputs(front_raw: str, back_raw: str, selected_line):
    selected_line_norm = normalize_line_value(selected_line)
    # '모름'은 추론을 막지 않도록 미선택과 같이 취급하고, 반환 시 선택값을 살린다.
    inferred_line = selected_line_norm if selected_line_norm not in (None, LINE_UNKNOWN) else None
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

    effective_line = inferred_line if inferred_line else selected_line_norm
    return cleaned[0], cleaned[1], effective_line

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

def is_low_confidence_reading(reading: dict, db_items=None, db_total=None) -> bool:
    """AI 1차 판독이 불확실해 자동 재판독(2회 추가)이 필요한지 결정한다.

    낮은 확신으로 보는 경우:
      - 앞·뒤 각인이 모두 없음
      - 분할선이 모름/미기재
      - 색·모양·제형이 모두 비어 있음
      - DB 후보 0건
      - DB 후보 6건 이상이면서 추정 약품명이 후보와 일치하지 않음
    고확신이면 1회로 끝내고, 저확신일 때만 최대 3회 판독·다수결로 간다.
    """
    if not reading:
        return True
    if not (reading.get("front") or reading.get("back")):
        return True
    if reading.get("line") in (None, LINE_UNKNOWN):
        return True
    if not (reading.get("color") or reading.get("shape") or reading.get("form")):
        return True
    if db_total is not None:
        if int(db_total) == 0:
            return True
        if int(db_total) >= 6:
            name_matched = any(
                "추정 약품명 일치" in str(it.get("_matched_note", ""))
                for it in (db_items or [])[:20]
            )
            if not name_matched:
                return True
    return False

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

def render_privacy_mask_controls(prefix: str, processed_img, file_id_key: str, default_pct: int = PRIVACY_MASK_DEFAULT_PCT, offline: bool = False, pill_overlap_check: bool = False):
    """상단 띠 방식 개인정보 가림 UI + 미리보기 + 로컬 OCR 검사를 렌더링하고,
    가림이 적용된 이미지와 전송 가능 여부를 반환한다.

    pill_overlap_check=True(낱알 1정 모드)이면 가림 밴드가 알약을 덮는지
    결정적으로 검사해 선제 경고를 띄운다.

    반환: (masked_img, privacy_safe, top_pct, mask_mode)
    """
    pct_key = f"{prefix}_mask_top_pct"
    mode_key = f"{prefix}_mask_mode"
    if pct_key not in st.session_state:
        st.session_state[pct_key] = default_pct
    if mode_key not in st.session_state:
        st.session_state[mode_key] = PRIVACY_MASK_MODE_BLACK

    with st.container(border=True):
        st.markdown("**🔒 개인정보 가림 설정 — AI 전송 전 이미지에 직접 적용**")
        if pill_overlap_check:
            if offline:
                st.caption("낱알 1정 모드 기본값은 0%(가림 없음)입니다. 알약 사진에는 환자 성명·주민등록번호가 없어 보통 그대로 두면 되고, 필요할 때만 비율을 올리세요. 오프라인 모드에서는 이미지를 외부로 전송하지 않습니다.")
            else:
                st.caption("낱알 1정 모드 기본값은 0%(가림 없음)입니다. 알약 사진에는 환자 성명·주민등록번호가 없어 보통 그대로 두면 되고, 필요할 때만 비율을 올리세요. 가림이 알약을 덮으면 아래에 경고가 표시됩니다.")
        elif offline:
            st.caption("상단의 환자 성명·주민등록번호 등이 보이는 부분을 '위에서부터 가릴 비율'로 지정하세요. 오프라인 모드에서는 이미지를 외부로 전송하지 않습니다. (알약이 가려지면 0%로 낮추세요)")
        else:
            st.caption("상단의 환자 성명·주민등록번호 등이 보이는 부분을 '위에서부터 가릴 비율'로 지정하세요. 지정한 영역은 AI 전송 전에 픽셀 단위로 가려집니다. (알약이 가려지면 0%로 낮추세요)")
        c_pct, c_mode = st.columns([1.15, 1])
        with c_pct:
            top_pct = st.slider(
                "위에서부터 가릴 비율 (%)",
                min_value=0,
                max_value=50,
                step=5,
                key=pct_key,
                help="0% = 가리지 않음 · 20% = 이미지 위쪽 1/5을 가림",
            )
        with c_mode:
            mask_mode = st.radio(
                "가림 방식",
                PRIVACY_MASK_MODES,
                horizontal=True,
                key=mode_key,
            )

        # 시간 로깅용(화면 노출 안 함 · 동작 변경 없음)
        _t_mask0 = time.perf_counter()
        masked_img = apply_privacy_mask(processed_img, top_pct, mask_mode)
        _overlap_hit = bool(pill_overlap_check and top_pct > 0 and detect_pill_mask_overlap(processed_img, top_pct))
        st.session_state[f"{prefix}_mask_ms_last"] = round((time.perf_counter() - _t_mask0) * 1000, 2)
        if offline:
            if top_pct > 0:
                prev_cap = f"🔒 가림 미리보기 — 상단 {top_pct}% {mask_mode} (오프라인 모드 · 전송 안 함)"
            else:
                prev_cap = "가림 미적용 미리보기 (오프라인 모드 · 전송 안 함)"
        elif top_pct > 0:
            prev_cap = f"🔒 가림 적용 미리보기 — 상단 {top_pct}% {mask_mode} (AI에는 이 이미지만 전송됨)"
        else:
            prev_cap = "가림 미적용 미리보기 — 이 이미지가 그대로 AI로 전송됩니다"
        # v1.3: 가림 밴드가 알약을 덮으면 미리보기·기존 안내문보다 먼저, 눈에 띄게 경고
        if _overlap_hit:
            st.warning("⚠️ 가림 영역이 알약을 덮고 있습니다. 가림 비율을 낮추거나 알약을 아래쪽에 놓아 주세요.")

        st.image(masked_img, caption=prev_cap, use_container_width=True)

        if offline:
            if top_pct > 0:
                st.info(f"🔒 개인정보 가림 영역: 상단 {top_pct}% ({mask_mode}) — 오프라인 모드에서는 이미지를 전송하지 않습니다")
            else:
                if pill_overlap_check:
                    st.info("🔓 개인정보 가림 없음(0%) — 오프라인 모드에서는 이미지를 전송하지 않습니다.")
                else:
                    st.warning("⚠️ 개인정보 가림 영역: 없음 (0%) — 오프라인 모드에서는 전송하지 않지만, 화면 공유 시 주의하세요.")
        elif top_pct > 0:
            st.success(f"🔒 개인정보 가림 영역: 상단 {top_pct}% ({mask_mode}) — 전송 전 적용됨")
        else:
            if pill_overlap_check:
                st.info("🔓 개인정보 가림 없음(0%) — 낱알 사진은 그대로 AI로 전송됩니다. (알약 사진에는 환자 정보가 없습니다)")
            else:
                st.warning("⚠️ 개인정보 가림 영역: 없음 (0%) — 원본 그대로 전송됩니다. 상단에 환자 정보가 있으면 가림 비율을 올려 주세요.")

        buf = io.BytesIO()
        masked_img.save(buf, format="PNG")
        ocr_available, ocr_hits, _ocr_reason = local_privacy_ocr_check(buf.getvalue())
        if not ocr_available:
            st.caption("로컬 검사 미설치 — 가림 미리보기로 확인해 주세요")
            privacy_safe = True
        elif ocr_hits:
            st.error(
                "⚠️ 로컬 검사에서 "
                + ", ".join(ocr_hits)
                + "가 감지되었습니다. 가림 영역을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요. (전송 차단됨)"
            )
            privacy_safe = False
        else:
            st.caption("✅ 로컬 검사 통과 — 가림 적용 이미지에서 주민등록번호 · 휴대폰 번호 패턴이 감지되지 않았습니다.")
            privacy_safe = True

        if st.button("🔁 이 가림 설정으로 다시 판독하기", key=f"{prefix}_mask_rescan", use_container_width=True):
            st.session_state[file_id_key] = ""
            st.rerun()

    return masked_img, privacy_safe, top_pct, mask_mode

def render_rotation_controls(deg_key: str, file_id_key: str, prefix: str):
    """사진 회전 컨트롤 — 기본은 접힌 상태. 회전 버튼을 누르면 자동으로 다시 판독된다. (v1.4)"""
    with st.expander("🔄 사진 회전 (각도가 틀어졌을 때만)", expanded=False):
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
        st.caption("회전 버튼을 누르면 바뀐 각도로 자동으로 다시 판독합니다.")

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

def calc_mfds_line_match(item: dict, line_val):
    """분할선 일치 여부를 반환한다. True/False, 판단하지 않음(None).

    '모름(unknown)'과 미선택은 None — 필터도 감점도 하지 않는다.
    """
    ln = normalize_line_value(line_val)
    if ln is None or ln == LINE_UNKNOWN:
        return None
    lines_combined = f"{item.get('LINE_FRONT') or ''} {item.get('LINE_BACK') or ''}"
    if ln == LINE_NONE:
        return ("+" not in lines_combined and "-" not in lines_combined)
    if ln == "+형":
        return ("+" in lines_combined)
    if ln == "-형":
        return ("-" in lines_combined)
    if ln == "기타":
        return bool(lines_combined.strip()) and "+" not in lines_combined and "-" not in lines_combined
    if ln == "분할선있음":
        return ("+" in lines_combined or "-" in lines_combined)
    return None

def calc_mfds_visual_hits(item: dict, color_val, shape_val, form_val, line_val, color2_val=None) -> list:
    color_val = normalize_visual_condition(color_val, COLOR_OPTIONS)
    color2_val = normalize_visual_condition(color2_val, COLOR_OPTIONS)
    if color2_val and color2_val == color_val:
        color2_val = None
    shape_val = normalize_visual_condition(shape_val, SHAPE_OPTIONS)
    form_val = normalize_visual_condition(form_val, FORM_OPTIONS)
    line_val = normalize_line_value(line_val)
    hits = []
    if color_val:
        synonyms = COLOR_SYNONYM_MAP.get(color_val, [color_val])
        if any(s in item["_c1"] or s in item["_c2"] or s in item["_color_all"] for s in synonyms):
            hits.append(color_val)
    if color2_val:
        synonyms2 = COLOR_SYNONYM_MAP.get(color2_val, [color2_val])
        if any(s in item["_c1"] or s in item["_c2"] or s in item["_color_all"] for s in synonyms2):
            hits.append(color2_val)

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

    if line_val and line_val != LINE_UNKNOWN:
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

PILL_DB_RESULT_PAGE_SIZE = 20
PILL_DB_RESULT_MAX = 100

def search_local_pill_db(front_txt: str, back_txt: str, color_val, shape_val, form_val, line_val, name_hint: str = "", return_total: bool = False, color2_val=None):
    """식약처 낱알 DB 검색.

    - name_hint(AI 추정 약품명)와 ITEM_NAME이 부분 일치하는 항목을 정렬 최우선으로 부스트한다.
    - 상한을 20건에서 PILL_DB_RESULT_MAX(100)건으로 늘려 정답이 20건 밖으로 밀려 사라지지 않게 한다.
    - return_total=True면 (items, is_strict_match, 전체건수) 3-튜플을 반환한다(기본은 기존과 동일한 2-튜플).
    """
    if not PILL_DB:
        return ([], False, 0) if return_total else ([], False)

    # v1.3: 색·모양·제형의 모름 계열 값은 필터하지 않는다(내부에서 None 처리).
    #       분할선은 필터에서 아예 빼고, 확인된 값일 때만 정렬 가점/감점에 쓴다.
    color_val = normalize_visual_condition(color_val, COLOR_OPTIONS)
    color2_val = normalize_visual_condition(color2_val, COLOR_OPTIONS)
    if color2_val and color2_val == color_val:
        color2_val = None
    shape_val = normalize_visual_condition(shape_val, SHAPE_OPTIONS)
    form_val = normalize_visual_condition(form_val, FORM_OPTIONS)
    line_norm = normalize_line_value(line_val)

    f_norm = clean_imprint_key(front_txt)
    b_norm = clean_imprint_key(back_txt)
    targets = [t for t in [f_norm, b_norm] if t]

    f_sim = to_similar_imprint(front_txt)
    b_sim = to_similar_imprint(back_txt)
    sim_targets = [t for t in [f_sim, b_sim] if t]

    # 분할선은 selected_vis_count(필터 조건 수)에 포함하지 않는다.
    selected_vis_count = sum(1 for x in [color_val, color2_val, shape_val, form_val] if x)

    def line_penalty_of(item):
        line_hit = calc_mfds_line_match(item, line_norm)
        if line_hit is None:
            return 0, None
        return (0 if line_hit else 1), line_hit

    # AI 추정 약품명 부분 일치 부스트용 키 (공백 제거·소문자, 제형/용량 접미사 제거본 포함)
    hint_keys = []
    hint_raw = re.sub(r"\s+", "", str(name_hint or "")).lower()
    if hint_raw and hint_raw not in ("없음", "none", "null", "-"):
        hint_short = re.sub(r"\s+", "", simplify_drug_keyword(str(name_hint or ""))).lower()
        for hk in [hint_short, hint_raw]:
            if hk and hk not in ("없음", "none", "null") and hk not in hint_keys:
                hint_keys.append(hk)

    def name_hint_boost(item):
        if not hint_keys:
            return 1
        nm = item.get("_name_norm", "")
        return 0 if any(hk in nm for hk in hint_keys) else 1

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

            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, None, color2_val=color2_val)
            line_penalty, line_hit = line_penalty_of(item)
            name_boost = name_hint_boost(item)
            item_copy = dict(item)
            notes = []
            if rank == 3:
                notes.append("유사문자 보정 일치(0↔O/1↔I↔L/5↔S/8↔B)")
            if hits:
                notes.append(f"식약처 조건 일치 ({', '.join(hits)})")
            if line_hit is True:
                notes.append("분할선 일치")
            if name_boost == 0:
                notes.append("추정 약품명 일치")
            if notes:
                item_copy["_matched_note"] = " · ".join(notes)

            # 분할선은 감점으로만 반영(사라지지 않음)
            sort_key = (name_boost, rank, -len(hits), line_penalty, len(item.get("ITEM_NAME", "")))
            if selected_vis_count > 0 and len(hits) == selected_vis_count:
                strict_matches.append((sort_key, item_copy))
            fallback_matches.append((sort_key, item_copy))
        else:
            if selected_vis_count == 0:
                continue
            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, None, color2_val=color2_val)
            if len(hits) == selected_vis_count:
                line_penalty, line_hit = line_penalty_of(item)
                item_copy = dict(item)
                note_parts = [f"식약처 조건 일치 ({', '.join(hits)})"]
                if line_hit is True:
                    note_parts.append("분할선 일치")
                name_boost = name_hint_boost(item)
                if name_boost == 0:
                    note_parts.append("추정 약품명 일치")
                item_copy["_matched_note"] = " · ".join(note_parts)
                strict_matches.append(((name_boost, 0, -len(hits), line_penalty, len(item.get("ITEM_NAME", ""))), item_copy))

    if strict_matches:
        strict_matches.sort(key=lambda x: x[0])
        total_count = len(strict_matches)
        out_items = [x[1] for x in strict_matches[:PILL_DB_RESULT_MAX]]
        return (out_items, True, total_count) if return_total else (out_items, True)

    fallback_matches.sort(key=lambda x: x[0])
    total_count = len(fallback_matches)
    out_items = [x[1] for x in fallback_matches[:PILL_DB_RESULT_MAX]]
    return (out_items, False, total_count) if return_total else (out_items, False)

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
    st.session_state["pill_ai_read"] = None
    fc, bc, el = normalize_imprint_inputs(p_obj["front"], p_obj["back"], p_obj["line"])
    st.session_state["prev_pill_sig"] = (fc, bc, p_obj["color"], p_obj["shape"], p_obj["form"], el)
    st.session_state["auto_fill_kpic_from_mfds"] = True

def pouch_pill_btn_label(idx: int, p_obj: dict) -> str:
    """📦 다중 스캔 — 2열 컴팩트 버튼 라벨: '🔍 1번 · 앞각인' (앞각인 없으면 외형 요약)."""
    front = str(p_obj.get("front") or "").strip()
    if front:
        summary = front
    else:
        summary = "·".join(
            str(p_obj.get(k) or "").strip() for k in ("color", "shape") if str(p_obj.get(k) or "").strip()
        )
        if not summary:
            summary = "·".join(
                str(p_obj.get(k) or "").strip() for k in ("form", "line") if str(p_obj.get(k) or "").strip()
            )
        summary = summary or "외형"
    if len(summary) > 12:
        summary = summary[:11] + "…"
    return f"🔍 {idx}번 · {summary}"

def reset_pill_form():
    st.session_state["last_pill_file_id"] = ""
    st.session_state["pill_rotate_deg"] = 0
    st.session_state["last_pouch_file_id"] = ""
    st.session_state["pouch_rotate_deg"] = 0
    st.session_state["pouch_pills"] = []
    st.session_state["pill_ai_read"] = None
    st.session_state["pouch_ai_read"] = None
    st.session_state["pill_analysis"] = ""
    st.session_state["pill_drug_name"] = ""
    st.session_state["pill_front"] = ""
    st.session_state["pill_back"] = ""
    st.session_state["pill_color"] = None
    st.session_state["pill_color2"] = None
    st.session_state["pill_shape"] = None
    st.session_state["pill_form"] = None
    st.session_state["pill_line"] = None
    st.session_state["prev_pill_sig"] = None
    st.session_state["pill_result_page"] = 1
    st.session_state["pill_uploader_ver"] = st.session_state.get("pill_uploader_ver", 0) + 1
    st.session_state["pouch_uploader_ver"] = st.session_state.get("pouch_uploader_ver", 0) + 1
    # v1.4: 보관 중인 업로드 사진과 위젯 상태도 함께 비운다.
    for _cache_k in ("pill_img_cache", "pouch_img_cache"):
        st.session_state.pop(_cache_k, None)
    st.session_state["pill_widget_had_file"] = False
    st.session_state["pouch_widget_had_file"] = False

def show_more_pill_candidates():
    st.session_state["pill_result_page"] = int(st.session_state.get("pill_result_page", 1)) + 1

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
    st.session_state["pill_color2"] = None
    st.session_state["pill_form"] = None
    st.session_state["pill_line"] = None
    st.session_state["pill_drug_name"] = drug_label
    st.session_state["pill_ai_read"] = None
    fc, bc, el = normalize_imprint_inputs(pf, pb, None)
    st.session_state["prev_pill_sig"] = (fc, bc, color_v, shape_v, None, el)
    st.session_state["pill_analysis"] = brief_text
    st.session_state["pill_scan_target"] = MODE_SINGLE_PILL
    st.session_state["active_tab"] = TAB_PILL
    sync_nav_state()
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

def apply_sample_photo(filename: str):
    base_dir = os.path.dirname(os.path.abspath(__file__))
    candidates = [
        os.path.join(base_dir, "samples", filename),
        os.path.join(base_dir, filename),
    ]
    found_path = next((p for p in candidates if os.path.exists(p)), None)
    if not found_path:
        st.session_state["_sample_photo_err"] = f"샘플 사진({filename})이 저장소에 없습니다."
        return
    with open(found_path, "rb") as f:
        data = f.read()
    st.session_state.pop("_sample_photo_err", None)
    st.session_state["pill_img_cache"] = {
        "bytes": data,
        "name": filename,
        "file_id": f"sample_{filename}",
        "mime": "image/jpeg",
        "is_sample": True,
    }
    st.session_state["pill_rot_deg"] = 0
    st.session_state["pill_analysis"] = None
    st.session_state["pill_ai_read"] = None
    st.session_state["pill_scan_target"] = MODE_SINGLE_PILL
    st.session_state["active_tab"] = TAB_PILL
    sync_nav_state()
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
    sync_nav_state()
    st.session_state["current_view"] = "APP"
    st.session_state["scroll_top_on_next_render"] = True

if not PILL_DB:
    st.warning("⚠️ `pills_db.json.gz` 파일을 찾을 수 없습니다. 깃허브 저장소 최상단에 파일이 업로드되어 있는지 확인해 주세요.")

# ==========================================
# 첫 화면 (HOME): 대형 헤더 + 삼색 신뢰도 배지 + 2분기 카드
# ==========================================
if st.session_state["current_view"] == "HOME":
    st.title("🚑 119 약물스캔")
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
    st.caption(f"📅 식약처 낱알 DB 기준일: {PILL_DB_BASELINE_DATE} · 🏷️ 앱 버전 {APP_VERSION}")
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
                    낱알 1정 · 약포지·여러 알 촬영 또는<br/>식별문자(앞·뒤) · 외형으로 고속 조회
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
    home_q = st.text_input(
        "🔎 약품명 · 성분 즉시 검색 (사진 없이 바로 조회)",
        key="home_quick_drug_search",
        placeholder="예: 플라빅스, 팔팔정, 엘리퀴스, 와파린, 타이레놀",
    ).strip()

    if home_q:
        _hq_lower = home_q.lower()
        _hq_compact = re.sub(r"\s+", "", _hq_lower)
        _hq_terms = [_hq_lower]
        if _hq_compact and _hq_compact not in _hq_terms:
            _hq_terms.append(_hq_compact)
        _hq_root = _hq_compact
        for _ in range(3):
            _hq_nxt = re.sub(
                r"(?:\d+(?:\.\d+)?\s*(?:mg|g|ml|mcg|밀리그램|밀리그람|마이크로그램)|필름코팅정|구강붕해정|연질캡슐|경질캡슐|서방정|캡슐|시럽|주사|정|액|약)$",
                "",
                _hq_root,
                flags=re.IGNORECASE,
            ).strip()
            if _hq_nxt and _hq_nxt != _hq_root and len(_hq_nxt) >= 2:
                if _hq_nxt not in _hq_terms:
                    _hq_terms.append(_hq_nxt)
                _hq_root = _hq_nxt
            else:
                break

        _db_all = PILL_DB or []
        _hq_scored = []
        for _it in _db_all:
            _nm = str(_it.get("ITEM_NAME") or "")
            _cls = str(_it.get("CLASS_NAME") or "")
            _nm_l = _nm.lower()
            _cls_l = _cls.lower()
            _hit_rank = None
            for _ti, _t in enumerate(_hq_terms):
                if _nm_l.startswith(_t):
                    _hit_rank = (0, _ti, len(_nm))
                    break
                if _t in _nm_l:
                    _hit_rank = (1, _ti, len(_nm))
                    break
                if _t in _cls_l:
                    _hit_rank = (2, _ti, len(_nm))
                    break
            if _hit_rank is not None:
                _hq_scored.append((_hit_rank, _it))

        _hq_scored.sort(key=lambda x: x[0])
        _hq_items = [x[1] for x in _hq_scored]

        _rf_names = list(_hq_terms) + [str(_it.get("ITEM_NAME") or "") for _it in _hq_items[:5]]
        _rf_fired = render_redflag_alerts(_rf_names, _hq_items[:5], prefix="home_rf")

        if _hq_items:
            _show_limit = 20 if st.session_state.get("home_quick_more", False) else 8
            st.caption(f"📋 식약처 DB 검색 결과: 총 {len(_hq_items):,}건 중 상위 {min(len(_hq_items), _show_limit)}건")
            for _idx_h, _it in enumerate(_hq_items[:_show_limit], start=1):
                with st.container(border=True):
                    _hc1, _hc2 = st.columns([1, 4])
                    with _hc1:
                        if _it.get("ITEM_IMAGE"):
                            st.image(_it["ITEM_IMAGE"], use_container_width=True)
                    with _hc2:
                        st.markdown(f"**{_idx_h}. {_it.get('ITEM_NAME') or '-'}**")
                        st.caption(
                            f"분류: {_it.get('CLASS_NAME') or '-'} · 제약: {_it.get('ENTP_NAME') or '-'}\n\n"
                            f"각인: 앞[{_it.get('PRINT_FRONT') or '-'}] / 뒤[{_it.get('PRINT_BACK') or '-'}] · "
                            f"{_it.get('COLOR_CLASS1') or '-'} / {_it.get('DRUG_SHAPE') or '-'} / {_it.get('FORM_CODE_NAME') or '-'}"
                        )
            if len(_hq_items) > 8:
                st.checkbox("검색 결과 더 보기 (최대 20건)", key="home_quick_more")
        elif not _rf_fired:
            st.info(f"'{home_q}'에 해당하는 약품이 식약처 낱알 DB에서 바로 잡히지 않아요. 성분명이나 앞·뒤 각인으로 '1. 알약만 있어요'에서 찾아보세요.")

    st.write("")
    st.button(
        "📚 부록) 주의 • 경고 및 증상별 현장처치 바로보기",
        key="home_go_appendix",
        use_container_width=True,
        on_click=enter_tab,
        args=(TAB_APPENDIX,),
    )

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
                    약포지 · 여러 알 <span style="color: #DC2626; font-size: 14px;">(비권장)</span>
                  </div>
                  <div style="font-size: 13.5px; color: #DC2626; line-height: 1.5; min-height: 48px;">
                    약포지나 흩어진 여러 알약을 한 번에 찍어 다중 검색<br/><b>비닐 빛 반사·뒤집힘으로 인식률은 낮음</b> (보조용)
                  </div>
                </div>
                """,
                unsafe_allow_html=True,
            )
            st.button(
                "📦 다중 스캔하기 (비권장)",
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
      <span style="font-weight:900; font-size:17px; letter-spacing:-0.02em;">🚑 119 약물스캔</span>
      <span style="font-size:11.5px; font-weight:700; opacity:0.65;">식약처 DB · 2023 표준지침</span>
    </div>
    """,
    unsafe_allow_html=True,
)

# ==========================================
# 상단 슬림 내비게이션 바 (v1.4: '🏠 처음으로' + 통합 4탭 1개 바)
#   💊 낱알 1정 · 📦 다중 스캔 · 📄 처방전 · 📚 부록
# ==========================================
nav_c1, nav_c2 = st.columns([1.8, 7.2], vertical_alignment="center")
with nav_c1:
    st.markdown("<span class='slim-nav-anchor'></span>", unsafe_allow_html=True)
    st.button("🏠 처음으로", key="btn_go_home", on_click=go_home, help="홈으로 이동", use_container_width=True)
with nav_c2:
    nav_selected = st.radio(
        "메뉴 선택",
        NAV_OPTIONS,
        horizontal=True,
        key="nav_selected",
        label_visibility="collapsed",
    )

# 통합 내비 선택 → 기존 탭(active_tab) · 스캔 모드(pill_scan_target) 상태로 반영
if nav_selected == NAV_RX:
    st.session_state["active_tab"] = TAB_RX
    selected_tab = TAB_RX
elif nav_selected == NAV_APPENDIX:
    st.session_state["active_tab"] = TAB_APPENDIX
    selected_tab = TAB_APPENDIX
else:
    st.session_state["active_tab"] = TAB_PILL
    st.session_state["pill_scan_target"] = MODE_SINGLE_PILL if nav_selected == NAV_SINGLE else MODE_POUCH_PILL
    selected_tab = TAB_PILL

# ------------------------------------------
# TAB 1: 약 낱알 식별
# ------------------------------------------
if selected_tab == TAB_PILL:
    is_single_mode = (st.session_state.get("pill_scan_target", MODE_SINGLE_PILL) == MODE_SINGLE_PILL)
    pill_photo_ready = False

    # 🔌 오프라인 모드 (v1.4): 토글 스위치만 눌렀을 때 켜진다.
    #    문구는 스위치와 분리된 안내 텍스트라서 글자를 스치거나 (?) 근처를 눌러도 바뀌지 않는다.
    _offline_help = (
        "켜면 Gemini API를 호출하지 않고 입력한 각인·외형 조건으로 식약처 낱알 DB만 검색합니다. "
        "레드플래그 경고와 부록 연결은 로컬 규칙으로 그대로 동작합니다."
    )
    col_off_sw, col_off_lbl = st.columns([1, 9], vertical_alignment="center")
    with col_off_sw:
        st.markdown("<span class='offline-toggle-anchor'></span>", unsafe_allow_html=True)
        if hasattr(st, "toggle"):
            offline_mode = st.toggle("오프라인 모드", key="pill_offline_mode", label_visibility="collapsed")
        else:
            offline_mode = st.checkbox("오프라인 모드", key="pill_offline_mode", label_visibility="collapsed")
    with col_off_lbl:
        if MD_HELP_SUPPORTED:
            st.markdown(
                "<span class='offline-toggle-label'>🔌 AI 없이 DB만으로 찾기 (오프라인 모드)</span>",
                unsafe_allow_html=True,
                help=_offline_help,
            )
        else:
            st.markdown(
                "<div style='display:flex; align-items:center; gap:6px;'>"
                "<span class='offline-toggle-label'>🔌 AI 없이 DB만으로 찾기 (오프라인 모드)</span>"
                f"<details class='lite-help'><summary>?</summary><div class='lite-help-body'>{html.escape(_offline_help)}</div></details>"
                "</div>",
                unsafe_allow_html=True,
            )
    offline_mode = bool(offline_mode)
    if offline_mode:
        st.info("🔌 AI 호출 없음 · 식약처 DB만 사용 중 — 사진 자동 판독과 AI 브리핑이 꺼지고, 각인·외형·약 이름 직접 검색만 동작합니다.")

    if is_single_mode:
        render_section_help(
            "1. 낱알 1정 촬영",
            "**📸 촬영 가이드 (낱알 1정 vs 📦 다중 스캔)**\n"
            "- **권장:** 낱알 1정만 바닥에 두고 각인이 잘 보이게 촬영\n"
            "- **비권장(📦 다중 스캔):** 약포지 비닐이나 흩어진 여러 알을 한 번에 찍으면 빛 반사·겹침으로 인식률 저하",
        )
        st.caption("ℹ️ 시럽·연고·점안액 등 외용약·액상약은 낱알 스캔 식별이 어려우니 약학정보원(KPIC)을 이용해 주세요.")

        pill_file = render_image_input(
            "📸 알약 1정 촬영 또는 앨범 선택",
            "알약 1정을 카메라로 가까이 촬영하세요",
            "pill",
        )
        pill_photo_ready = pill_file is not None

        if pill_file is None:
            st.session_state["last_pill_file_id"] = ""
            st.session_state["pill_rotate_deg"] = 0
        else:
            try:
                cur_deg = st.session_state["pill_rotate_deg"]
                _t_prep0 = time.perf_counter()
                p_orig, p_proc = prepare_image(pill_file, cur_deg)
                _prep_ms = (time.perf_counter() - _t_prep0) * 1000
            except Exception:
                st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
                st.stop()

            # 🔒 AI 전송 전 결정적 개인정보 가림(상단 띠 방식) + 미리보기 + 로컬 OCR 검사
            p_masked, pill_privacy_safe, pill_mask_pct, pill_mask_mode = render_privacy_mask_controls(
                "pill", p_proc, "last_pill_file_id",
                default_pct=PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL, offline=offline_mode, pill_overlap_check=True
            )
            _mask_ms = st.session_state.get("pill_mask_ms_last", 0.0)
            if cur_deg:
                st.caption(f"↻ 회전 {cur_deg}° 적용됨")

            cur_pill_id = f"{getattr(pill_file, 'file_id', pill_file.name)}_{pill_file.size}_{cur_deg}"
            if cur_pill_id != st.session_state.get("pill_flow_file_id"):
                st.session_state["pill_flow_file_id"] = cur_pill_id
                st.session_state["pill_flow_started_at"] = time.perf_counter()
            st.session_state["pill_timing_prep_ms"] = round(_prep_ms, 2)
            if offline_mode:
                st.info("🔌 오프라인 모드 — 사진 자동 판독(AI)을 실행하지 않습니다. 아래 2번 칸에 각인·외형을 직접 입력해 검색하세요.")
            elif not pill_privacy_safe:
                st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif cur_pill_id != st.session_state["last_pill_file_id"]:
                pill_prompt = """
                당신은 119 구급대원을 보조하는 응급의학 약물 판독 AI입니다.
                첨부된 알약 사진을 보고 대한민국 식약처(MFDS) 낱알식별 기준 및 「2023년 개정 119구급대원 현장응급처치 표준지침」에 맞춰 출력하세요.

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
                (사진에서 한쪽 면에 보이는 영어/숫자 각인만 대문자로 적기. 분할선·가운뎃점(·)·하이픈(-)·슬래시(/) 제거. 앞·뒤가 함께 보이면 사진의 왼쪽/위쪽 면 각인을 적고, 없으면 '없음')

                [뒷면각인]
                (같은 사진 안에 반대편 면이 함께 보이면 그 면의 각인을 대문자로 적되, 무지(분할선·십자홈·원형 테두리만 있는 면)이거나 글자가 없으면 반드시 '없음'으로 적으세요. 보이지 않는 각인을 만들어내지 마세요.)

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
                with st.status("⚡ AI 알약 판독 진행 중...", expanded=True) as status:
                    try:
                        mask_note = f"상단 {pill_mask_pct}% {pill_mask_mode}" if pill_mask_pct > 0 else "가림 없음(0%)"
                        st.write(f"① 이미지 선명도 · 대비 보정 · 개인정보 가림 적용 완료 ({mask_note})")
                        st.write("② 각인 문자 · 분할선 · 외형 AI 판독 중...")
                        _t_ai0 = time.perf_counter()
                        p_res = call_gemini_safe(
                            [pill_prompt, p_masked],
                            {"temperature": 0.1, "max_output_tokens": 450},
                        )
                        _ai_ms_list = [round((time.perf_counter() - _t_ai0) * 1000, 1)]
                        _raw_first = mask_sensitive_info(p_res.text)
                        readings = [parse_pill_reading_text(_raw_first)]

                        st.write("③ 식약처 낱알 DB · 2023 표준지침 대조 중...")
                        # 1차 판독의 확신도를 먼저 본다. 확신이 낮을 때만 앱이 알아서 2회 더 판독한다.
                        _r0 = readings[0]
                        _fc0, _bc0, _el0 = normalize_imprint_inputs(_r0["front"], _r0["back"], _r0["line"])
                        _probe_items, _, _probe_total = search_local_pill_db(
                            _fc0, _bc0, _r0["color"], _r0["shape"], _r0["form"], _el0,
                            name_hint=_r0["drug"], return_total=True,
                        )
                        _low_conf = AI_REREAD_LOW_CONFIDENCE and is_low_confidence_reading(_r0, _probe_items, _probe_total)
                        if _low_conf:
                            st.write(f"④ 확신도가 낮아 자동 재판독 {AI_REREAD_EXTRA_COUNT}회 추가 중... (최대 {AI_MULTI_VOTE_COUNT}회)")
                            for _extra_i in range(AI_REREAD_EXTRA_COUNT):
                                _t_ai1 = time.perf_counter()
                                p_res = call_gemini_safe(
                                    [pill_prompt, p_masked],
                                    {"temperature": 0.1, "max_output_tokens": 450},
                                )
                                _ai_ms_list.append(round((time.perf_counter() - _t_ai1) * 1000, 1))
                                readings.append(parse_pill_reading_text(mask_sensitive_info(p_res.text)))

                        if len(readings) >= 2:
                            # 필드별 다수결. 분할선은 과반이 없으면 '모름'(필터·감점 없음)으로 안전 처리.
                            new_f = majority_pick([r["front"] for r in readings], readings[0]["front"])
                            new_b = majority_pick([r["back"] for r in readings], readings[0]["back"])
                            new_c = majority_pick([r["color"] for r in readings], readings[0]["color"])
                            new_c2 = majority_pick([r.get("color2") for r in readings], readings[0].get("color2"))
                            new_s = majority_pick([r["shape"] for r in readings], readings[0]["shape"])
                            new_fm = majority_pick([r["form"] for r in readings], readings[0]["form"])
                            new_ln = majority_pick([r["line"] for r in readings], LINE_UNKNOWN)
                            new_drug = majority_pick([r["drug"] for r in readings], readings[0]["drug"])
                            brief = readings[0]["brief"]
                        else:
                            new_f, new_b = _r0["front"], _r0["back"]
                            new_c, new_c2 = _r0["color"], _r0.get("color2")
                            new_s, new_fm, new_ln = _r0["shape"], _r0["form"], _r0["line"]
                            new_drug = _r0["drug"]
                            brief = _r0["brief"]

                        # 시간 로깅용(화면 미노출 · 동작 변경 없음)
                        _flow_total_ms = round((time.perf_counter() - st.session_state.get("pill_flow_started_at", time.perf_counter())) * 1000, 1)
                        st.session_state["pill_timing_ai_ms"] = _ai_ms_list
                        st.session_state["pill_timing_readings"] = len(readings)
                        st.session_state["pill_timing_low_conf"] = bool(_low_conf)
                        st.session_state["pill_timing_total_ms"] = _flow_total_ms
                        logger.info(
                            "[TIMING] pill_readings=%d low_conf=%s prep_ms=%.1f mask_ms=%.1f ai_ms=%s db_probe_total=%s total_ms=%.1f",
                            len(readings), _low_conf, st.session_state.get("pill_timing_prep_ms", -1.0),
                            _mask_ms, _ai_ms_list, _probe_total, _flow_total_ms,
                        )

                        st.session_state["pill_timing_pending"] = True
                        st.session_state["last_pill_file_id"] = cur_pill_id
                        st.session_state["pill_drug_name"] = new_drug
                        st.session_state["pill_front"] = new_f
                        st.session_state["pill_back"] = new_b
                        st.session_state["pill_color"] = new_c
                        st.session_state["pill_color2"] = new_c2
                        st.session_state["pill_shape"] = new_s
                        st.session_state["pill_form"] = new_fm
                        st.session_state["pill_line"] = new_ln
                        fc, bc, el = normalize_imprint_inputs(new_f, new_b, new_ln)
                        st.session_state["prev_pill_sig"] = (fc, bc, new_c, new_c2, new_s, new_fm, el)
                        # v1.4-T: AI가 사진에서 읽은 결과를 'AI 사진 판독 결과' 카드용으로 보관한다.
                        st.session_state["pill_ai_read"] = {
                            "front": new_f, "back": new_b, "color": new_c, "color2": new_c2,
                            "shape": new_s, "form": new_fm, "line": new_ln, "drug": new_drug,
                            "sig": (fc, bc, new_c, new_c2, new_s, new_fm, el),
                            "readings": len(readings), "low_conf": bool(_low_conf),
                            "ai_ms": _ai_ms_list, "total_ms": _flow_total_ms,
                            "raw": _raw_first,
                        }
                        st.session_state["pill_analysis"] = brief
                        st.session_state["auto_fill_kpic_from_mfds"] = True

                        status.update(label="✅ 알약 판독 및 DB 대조 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 알약 자동 판독 오류", state="error", expanded=True)
                        st.error(f"알약 자동 판독 오류: {e}")

            render_rotation_controls("pill_rotate_deg", "last_pill_file_id", "pill")

    else:
        render_section_help(
            "1. 📦 다중 스캔 — 약포지 · 여러 알 한 번에 (비권장)",
            "**⚠️ 다중 스캔 촬영 팁**\n"
            "- 알약끼리 겹치지 않게 떨어뜨려 놓고 각인이 보이는 면이 위로 오게 촬영하세요.\n"
            "- 약포지 비닐은 펴서 빛 반사가 적은 각도를 찾아 촬영하세요.",
        )
        st.warning("⚠️ **비권장 기능:** 약포지나 바닥에 흩어진 여러 알약을 한 번에 찍어 다중 검색하는 기능입니다. 비닐 빛 반사·겹침·뒤집힌 알약 때문에 인식률이 낮습니다. 가급적 **낱알 1정 촬영** 또는 아래 **식별문자 직접 입력**을 이용해 주세요.")
        pouch_file = render_image_input(
            "📸 약포지 · 여러 알 한꺼번에 촬영 또는 앨범 선택",
            "여러 알약이 한 화면에 다 들어오게 담아 촬영하세요",
            "pouch",
        )
        pill_photo_ready = pouch_file is not None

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

            # 🔒 AI 전송 전 결정적 개인정보 가림(상단 띠 방식) + 미리보기 + 로컬 OCR 검사
            po_masked, pouch_privacy_safe, pouch_mask_pct, pouch_mask_mode = render_privacy_mask_controls(
                "pouch", po_proc, "last_pouch_file_id", default_pct=PRIVACY_MASK_DEFAULT_PCT, offline=offline_mode
            )
            if cur_p_deg:
                st.caption(f"↻ 회전 {cur_p_deg}° 적용됨")

            cur_pouch_id = f"{getattr(pouch_file, 'file_id', pouch_file.name)}_{pouch_file.size}_{cur_p_deg}"
            if offline_mode:
                st.info("🔌 오프라인 모드 — 약포지·여러 알 자동 분리(AI)를 실행하지 않습니다. 낱알 1정 모드에서 각인·외형을 직접 입력하거나 아래 약 이름 검색을 이용하세요.")
            elif not pouch_privacy_safe:
                st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif cur_pouch_id != st.session_state["last_pouch_file_id"]:
                pouch_prompt = """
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
                with st.status("⚡ 약포지 · 여러 알 분리 분석 중...", expanded=True) as status:
                    try:
                        st.write(f"① 약포지·여러 알 이미지 선명도 보정 · 개인정보 가림 적용 완료 (상단 {pouch_mask_pct}% {pouch_mask_mode})")
                        st.write("② 개별 알약 위치 · 외형 · 각인 분리 중...")
                        _t_po0 = time.perf_counter()
                        po_res = call_gemini_safe(
                            [pouch_prompt, po_masked],
                            {
                                "temperature": 0.1,
                                "max_output_tokens": 900,
                                "response_mime_type": "application/json",
                            },
                        )
                        _po_ms = round((time.perf_counter() - _t_po0) * 1000, 1)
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
                            c_val = normalize_visual_condition(p_item.get("color"), COLOR_OPTIONS)
                            s_val = normalize_visual_condition(p_item.get("shape"), SHAPE_OPTIONS)
                            fm_val = normalize_visual_condition(p_item.get("form"), FORM_OPTIONS)
                            ln_val = normalize_line_value(p_item.get("line"))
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

                        # v1.4-T: 알약별로 식약처 DB 후보가 몇 건 나오는지 미리 세어 두고(카드 근거용),
                        #         AI가 읽은 결과를 'AI 사진 판독 결과' 카드용으로 보관한다.
                        for c_pill in clean_pills:
                            _c_fc, _c_bc, _c_el = normalize_imprint_inputs(c_pill["front"], c_pill["back"], c_pill["line"])
                            _c_items, _, _c_total = search_local_pill_db(
                                _c_fc, _c_bc, c_pill["color"], c_pill["shape"], c_pill["form"], _c_el,
                                return_total=True,
                            )
                            c_pill["_db_matches"] = int(_c_total)

                        st.session_state["last_pouch_file_id"] = cur_pouch_id
                        st.session_state["pouch_pills"] = clean_pills
                        st.session_state["pouch_ai_read"] = {
                            "pills": [dict(p) for p in clean_pills],
                            "ai_ms": _po_ms,
                            "raw": mask_sensitive_info(po_res.text or ""),
                        }
                        status.update(label=f"✅ 총 {len(clean_pills)}개 알약 분리 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 약포지 · 여러 알 분리 분석 오류", state="error", expanded=True)
                        st.error(f"약포지 · 여러 알 분리 분석 오류: {e}")

            render_rotation_controls("pouch_rotate_deg", "last_pouch_file_id", "pouch")

        if st.session_state["pouch_pills"]:
            # v1.4-T: 💊 낱알 1정 · 📄 처방전과 같은 모양의 'AI 사진 판독 결과' 카드
            _pouch_conf_lv, _pouch_conf_tx = calc_pouch_confidence(st.session_state["pouch_pills"])
            _pouch_ai_r = st.session_state.get("pouch_ai_read") or {}
            _pouch_meta = []
            _pouch_sec = fmt_ai_sec(_pouch_ai_r.get("ai_ms"))
            if _pouch_sec:
                _pouch_meta.append(f"⏱ AI 판독 {_pouch_sec}")
            _pouch_meta.append(f"📦 {len(st.session_state['pouch_pills'])}개 알약 분리")
            render_ai_read_card(
                _pouch_conf_lv,
                _pouch_conf_tx,
                build_pouch_ai_read_rows(st.session_state["pouch_pills"]),
                meta=" · ".join(_pouch_meta),
                raw_text=_pouch_ai_r.get("raw") or "",
                raw_title="📄 AI 분리 판독 원문(JSON) 보기",
            )
            st.success(f"📦 총 **{len(st.session_state['pouch_pills'])}개**의 알약이 감지되었습니다. 조회할 알약 버튼을 누르세요.")
            # v1.4-T-1219: 세로 테두리 박스 목록 → 가로 2열(한 줄 최대 2개) 컴팩트 버튼 그리드.
            # 버튼 라벨은 '🔍 1번 · 앞각인'(앞각인 없으면 외형 요약), 클릭 동작·키는 기존과 동일.
            with st.container(key="pill-grid-2col"):
                for idx, p_obj in enumerate(st.session_state["pouch_pills"], start=1):
                    st.button(
                        pouch_pill_btn_label(idx, p_obj),
                        key=f"apply_pouch_{idx}",
                        on_click=apply_pouch_pill,
                        args=(p_obj,),
                        use_container_width=True,
                    )

    render_section_help(
        "2. 식별문자(앞·뒤) 입력 · 조회",
        "**💡 분할선 · 두 줄 각인 입력 예시**\n"
        "- 음각 분할선(-, +)은 글자가 아닙니다.\n"
        "- 위 `DW` / 아래 `LXN` → `DWLXN`으로 붙여서 입력",
    )
    st.caption("※ 유사 문자(`0↔O`, `1↔I↔L`, `5↔S`, `8↔B`) 자동 보정 · 각인 없는 무지 연질캡슐은 색·모양·제형만 입력해도 후보가 나옵니다")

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
        st.markdown('<div class="visual-cond-anchor"></div>', unsafe_allow_html=True)
        st.markdown("**🎨 외형 조건 선택 (모양 · 색상 · 제형 · 분할선)**")
        sel_shape = single_chip_selector("모양선택", SHAPE_OPTIONS, "pill_shape")
        sel_color = single_chip_selector("주색상 (식약처 16색)", COLOR_OPTIONS, "pill_color")
        sel_color2 = single_chip_selector("보조색상 (2색 캡슐용 · 선택)", COLOR_OPTIONS, "pill_color2")
        col_fm, col_ln = st.columns(2)
        with col_fm:
            sel_form = single_chip_selector("제형선택", FORM_OPTIONS, "pill_form")
        with col_ln:
            sel_line = single_chip_selector("분할선", LINE_OPTIONS, "pill_line")

    front_clean, back_clean, effective_line = normalize_imprint_inputs(front_raw, back_raw, sel_line)
    # '모름'은 입력 조건으로 세지 않고, 분할선이 확인된 경우에만 조건 표시·AI 설명에 넣는다.
    effective_line_norm = normalize_line_value(effective_line)
    line_for_cond = effective_line if effective_line_norm not in (None, LINE_UNKNOWN) else None

    cur_pill_sig = (front_clean, back_clean, sel_color, sel_color2, sel_shape, sel_form, effective_line)
    if st.session_state["prev_pill_sig"] is not None and st.session_state["prev_pill_sig"] != cur_pill_sig:
        st.session_state["pill_drug_name"] = ""
        st.session_state["pill_analysis"] = ""
        st.session_state["pill_result_page"] = 1
        # 사진 판독 후 사용자가 각인·외형을 바꾸면, 원본 AI 판독 카드는 지금 값이 아니므로
        # 화면에서 숨긴다(기록은 남겨 두고, 값을 원래대로 돌리면 카드가 다시 보인다).
    st.session_state["prev_pill_sig"] = cur_pill_sig

    has_any_input = any([front_clean, back_clean, sel_color, sel_color2, sel_shape, sel_form, line_for_cond])
    if has_any_input:
        # AI 추정 약품명(pill_drug_name) 일치 항목을 정렬 최우선으로 부스트 + 전체 건수 반환
        _t_db0 = time.perf_counter()
        pill_items, is_strict_match, pill_total_count = search_local_pill_db(
            front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
            name_hint=st.session_state.get("pill_drug_name", ""),
            return_total=True,
            color2_val=sel_color2,
        )
        _db_ms = round((time.perf_counter() - _t_db0) * 1000, 2)
        if st.session_state.get("pill_timing_pending"):
            st.session_state["pill_timing_pending"] = False
            _total_to_result_ms = round((time.perf_counter() - st.session_state.get("pill_flow_started_at", time.perf_counter())) * 1000, 1)
            logger.info(
                "[TIMING] pill_result db_ms=%.2f readings=%s ai_ms=%s total_to_result_ms=%.1f candidates=%s",
                _db_ms, st.session_state.get("pill_timing_readings"), st.session_state.get("pill_timing_ai_ms"),
                _total_to_result_ms, pill_total_count,
            )
    else:
        pill_items, is_strict_match, pill_total_count = [], False, 0

    if st.session_state["auto_fill_kpic_from_mfds"]:
        st.session_state["auto_fill_kpic_from_mfds"] = False
        if not st.session_state["pill_drug_name"] and pill_items:
            st.session_state["pill_drug_name"] = simplify_drug_keyword(pill_items[0].get("ITEM_NAME", ""))

    col_run, col_reset = st.columns([2.2, 1])
    with col_run:
        if offline_mode:
            run_criteria_ai = False
            st.caption("🔌 AI 호출 없음 · 식약처 DB만 사용 (AI 후보 판별 버튼 숨김)")
        else:
            run_criteria_ai = st.button("🔍 AI 후보 약품 · 표준지침 판별", type="primary", use_container_width=True)
    with col_reset:
        st.button("🔄 초기화", on_click=reset_pill_form, use_container_width=True)

    pill_total_display = max(pill_total_count, len(pill_items))
    if has_any_input:
        # 결과 최상단: AI 판독 카드(사진 판독 직후) 또는 식약처 DB 매칭 3단계 확신도 배지
        conf_level, conf_text = calc_pill_confidence(pill_items, pill_total_count, front_clean, back_clean)
        _pill_ai_r = st.session_state.get("pill_ai_read")
        # 카드에는 낱알 1정 사진 판독값이 들어가므로, 낱알 1정 모드에서 그 값이 그대로일 때만 보인다.
        # (다중 스캔은 자체 카드를 쓰고, 여기서는 기존처럼 확신도 배지만 보인다)
        if _pill_ai_r and is_single_mode and _pill_ai_r.get("sig") == cur_pill_sig:
            _ai_meta = []
            _n_read = int(_pill_ai_r.get("readings") or 1)
            if _n_read >= 2:
                _ai_meta.append(f"🔁 저확신으로 {_n_read}회 자동 재판독 · 다수결 확정")
            else:
                _ai_meta.append("🔁 1회 판독 (확신도 충분)")
            _ai_sec = fmt_ai_sec(_pill_ai_r.get("ai_ms"))
            if _ai_sec:
                _ai_meta.append(f"⏱ AI 판독 {_ai_sec}")
            _flow_sec = fmt_ai_sec(_pill_ai_r.get("total_ms"))
            if _flow_sec:
                _ai_meta.append(f"사진 올린 뒤 화면까지 {_flow_sec}")
            render_ai_read_card(
                conf_level,
                conf_text,
                build_pill_ai_read_rows(_pill_ai_r, pill_total_display, is_strict_match),
                meta=" · ".join(_ai_meta),
                raw_text=_pill_ai_r.get("raw") or "",
                raw_title="📄 AI 1차 판독 원문 보기",
            )
        else:
            render_result_badge_row(conf_level, conf_text)

    pill_rf_ids = render_redflag_alerts([st.session_state.get("pill_drug_name", "")], pill_items, is_single_pill_tab=True, prefix="pill_rf") or set()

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
            if sel_color2 and sel_color2 != sel_color:
                cond_list.append(f"보조색상:{sel_color2}")
            if sel_form:
                cond_list.append(f"제형:{sel_form}")
            if line_for_cond:
                cond_list.append(f"분할선:{line_for_cond}")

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
                    st.write(f"① 식약처 DB 후보 {max(pill_total_count, len(pill_items))}건 추출 완료")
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

    if (not offline_mode) and st.session_state["pill_analysis"]:
        st.subheader("🩺 AI 현장 브리핑")
        st.caption("AI가 입력 조건과 식약처 DB 후보를 바탕으로 요약한 참고 브리핑입니다. 같은 규칙은 위 현장 필독 경고에서 이미 표시되어 중복 생략됩니다.")
        render_structured_briefing(st.session_state["pill_analysis"], prefix="pill", skip_rule_ids=pill_rf_ids)

    if offline_mode:
        st.markdown("**🔎 약 이름으로 직접 찾기 (오프라인 DB 검색)**")
        st.caption("AI 호출 없이 식약처 낱알 DB에서 약품명이 부분 일치하는 항목을 최대 4건 찾습니다.")
        offline_name_query = st.text_input(
            "약품명 일부 입력 (예: 타이레놀, 플라빅스, 노바스크)",
            key="pill_offline_name_query",
            placeholder="예: 플라빅스",
        ).strip()
        if offline_name_query:
            offline_name_items = search_local_drug_by_name(offline_name_query)
            if offline_name_items:
                st.caption(f"🔎 '{offline_name_query}' 이름 일치 **{len(offline_name_items)}건** (최대 4건 표시)")
                render_mfds_cards(offline_name_items)
                render_redflag_alerts(
                    [offline_name_query],
                    offline_name_items,
                    is_single_pill_tab=True,
                    prefix="pill_name_rf",
                    skip_rule_ids=pill_rf_ids,
                )
            else:
                st.warning(f"식약처 낱알 DB에서 '{offline_name_query}' 이름이 일치하는 항목을 찾지 못했습니다.")

    # v1.4: 사진·각인·외형 입력이 없는 초기 화면에서는 3번 결과 영역(빈 안내 박스)을 숨긴다.
    #       사진이 준비되었거나 검색 조건이 입력됐을 때만 자연스럽게 나타나게 한다.
    if has_any_input or pill_photo_ready:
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
        if sel_color2 and sel_color2 != sel_color:
            active_conds.append(f"보조색: {sel_color2}")
        if sel_form:
            active_conds.append(f"제형: {sel_form}")
        if line_for_cond:
            active_conds.append(f"분할선: {line_for_cond}")

        chips_html = "".join(f"<span class='cond-chip'>{html.escape(c)}</span>" for c in active_conds)
        st.markdown(f"<div style='margin-bottom: 8px;'>{chips_html}</div>", unsafe_allow_html=True)

        if pill_items:
            total_n = max(pill_total_count, len(pill_items))

            # 앞면만 입력된 경우: 작업 3-2 안내와 연동해 결과 상단에 함께 표시
            if front_clean and not back_clean and total_n >= 2:
                st.warning("🔄 뒷면 각인이 함께 보이면 추가로 입력하거나, 알약을 뒤집어 한 번 더 촬영해 주세요 — 뒷면 각인을 추가하면 후보가 줄어듭니다")

            cur_page = max(1, int(st.session_state.get("pill_result_page", 1)))
            max_available = min(PILL_DB_RESULT_MAX, len(pill_items))
            shown_n = min(cur_page * PILL_DB_RESULT_PAGE_SIZE, max_available)

            if is_strict_match:
                st.success(f"선택한 식약처 조건과 정확히 일치하는 의약품 **전체 {total_n}건** 중 **{shown_n}건** 표시")
            else:
                st.info(f"각인(유사문자 보정 포함) 일치 의약품 **전체 {total_n}건** 중 **{shown_n}건** 표시")

            if total_n > PILL_DB_RESULT_MAX:
                st.caption(f"📋 전체 {total_n}건 중 상위 {PILL_DB_RESULT_MAX}건까지 표시합니다. 뒷면 각인 등 조건을 추가하면 후보를 좁힐 수 있습니다.")
            elif shown_n < max_available:
                st.caption(f"📋 전체 {total_n}건 중 {shown_n}건 표시 (아래 '후보 더 보기'로 최대 {max_available}건까지 볼 수 있습니다)")
            else:
                st.caption(f"📋 전체 {total_n}건 중 {shown_n}건 표시")

            render_mfds_cards(pill_items[:shown_n])

            if shown_n < max_available:
                remain = max_available - shown_n
                st.button(
                    f"⬇️ 후보 더 보기 (+{min(PILL_DB_RESULT_PAGE_SIZE, remain)}건 · 남은 {remain}건)",
                    key="pill_show_more_btn",
                    on_click=show_more_pill_candidates,
                    use_container_width=True,
                )
        else:
            st.warning("식약처 DB에서 일치하는 항목을 찾지 못했습니다.")
    elif pill_photo_ready:
        st.caption("📷 사진이 준비되었습니다. AI 판독이 끝나거나 위 2번 칸에 각인·외형을 입력하면 식약처 낱알 DB 후보가 여기에 표시됩니다.")

    # v1.4: 하단 수동 조회(식약처 원문 · 약학정보원)는 접이식으로 두어 초기 화면을 짧게 유지한다.
    with st.expander("🔗 식약처 원문 · 약학정보원(KPIC) 직접 조회", expanded=False):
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

    if has_any_input:
        summary_parts = [
            f"앞 각인: {front_clean or '없음'}",
            f"뒤 각인: {back_clean or '없음'}",
            f"색상: {sel_color or '미선택'}",
            f"모양: {sel_shape or '미선택'}",
            f"제형: {sel_form or '미선택'}",
            f"분할선: {effective_line or '미선택'}",
        ]
        st.markdown("**🧾 입력값 요약**")
        st.caption(" · ".join(summary_parts))
        st.caption(f"🏷️ 앱 버전 {APP_VERSION} · 📅 식약처 낱알 DB 기준일 {PILL_DB_BASELINE_DATE} · 식약처 DB 조회 후보 {pill_total_display}건")
    render_result_disclaimer()

# ------------------------------------------
# TAB 2: 처방전 촬영 (다중 약품 동시 추출 및 검색)
# ------------------------------------------
elif selected_tab == TAB_RX:
    st.warning("🔒 **개인정보 보호 안내:** 환자 **성명·주민등록번호**는 손으로 가리거나 잘라서 촬영해 주세요. 촬영 후 아래 **🔒 개인정보 가림 설정**에서 상단 가림 비율을 지정하면 AI 전송 전에 이미지에서 자동으로 가려집니다.")
    st.caption("ℹ️ 처방전 스캔은 AI 호출이 필요합니다. AI를 쓸 수 없는 환경에서는 **💊 낱알 탭**의 '🔌 AI 없이 DB만으로 찾기(오프라인 모드)'를 이용해 주세요.")

    render_section_help(
        "1. 처방전 촬영 · 업로드",
        "**📸 처방전 촬영 가이드**\n"
        "- 약품 목록이 잘리지 않게 한 장에 담아 선명하게 촬영하세요.",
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

        # 🔒 AI 전송 전 결정적 개인정보 가림(상단 띠 방식) + 미리보기 + 로컬 OCR 검사
        rx_masked, rx_privacy_safe, rx_mask_pct, rx_mask_mode = render_privacy_mask_controls(
            "rx", rx_proc, "last_rx_file_id", default_pct=PRIVACY_MASK_DEFAULT_PCT
        )
        if cur_rx_deg:
            st.caption(f"↻ 회전 {cur_rx_deg}° 적용됨")

        cur_rx_id = f"{getattr(rx_file, 'file_id', rx_file.name)}_{rx_file.size}_{cur_rx_deg}"
        if not rx_privacy_safe:
            st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
        elif cur_rx_id != st.session_state["last_rx_file_id"]:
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
                    st.write(f"① 처방전 이미지 보정 · 개인정보 가림 적용 완료 (상단 {rx_mask_pct}% {rx_mask_mode})")
                    st.write("② 처방 의약품 전체 추출 및 기저질환 분석 중...")
                    _t_rx0 = time.perf_counter()
                    res = call_gemini_safe(
                        [rx_prompt, rx_masked],
                        {"temperature": 0.1, "max_output_tokens": 900},
                    )
                    _rx_ms = round((time.perf_counter() - _t_rx0) * 1000, 1)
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
                        parsed_drugs = []
                        st.session_state["rx_drug_list"] = ""

                    # v1.4-T: AI가 읽은 처방전 내용을 'AI 사진 판독 결과' 카드용으로 보관한다.
                    st.session_state["rx_ai_read"] = {
                        "drugs": list(parsed_drugs),
                        "drug_list_str": st.session_state["rx_drug_list"],
                        "ai_ms": _rx_ms,
                        "raw": full_text,
                    }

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

    rx_rf_ids = set()
    _rx_conf_level, _rx_conf_text = calc_rx_confidence(rx_drugs, rx_db_map)
    _rx_ai_r = st.session_state.get("rx_ai_read")
    if _rx_ai_r:
        # v1.4-T: 💊 낱알 1정 · 📦 다중 스캔과 같은 모양의 'AI 사진 판독 결과' 카드
        _rx_meta = []
        _rx_sec = fmt_ai_sec(_rx_ai_r.get("ai_ms"))
        if _rx_sec:
            _rx_meta.append(f"⏱ AI 판독 {_rx_sec}")
        _rx_meta.append("📄 처방전 판독 1회")
        if _rx_ai_r.get("drug_list_str", "") != rx_raw_input:
            _rx_meta.append("✏️ 약품 목록이 판독 후 수정됨")
        render_ai_read_card(
            _rx_conf_level,
            _rx_conf_text,
            build_rx_ai_read_rows(rx_drugs, rx_db_map),
            meta=" · ".join(_rx_meta),
            raw_text=_rx_ai_r.get("raw") or "",
            raw_title="📄 AI가 읽은 처방전 원문 보기",
        )
    elif rx_drugs:
        render_result_badge_row(_rx_conf_level, _rx_conf_text)

    if rx_drugs:
        rx_rf_ids = render_redflag_alerts(rx_drugs, all_rx_db_items, is_single_pill_tab=False, prefix="rx_rf") or set()

    if st.session_state["rx_analysis"]:
        st.subheader("🩺 AI 현장 브리핑")
        st.caption("AI가 처방전 판독 결과와 식약처 DB 후보를 바탕으로 요약한 참고 브리핑입니다. 같은 규칙은 위 현장 필독 경고에서 이미 표시되어 중복 생략됩니다.")
        render_structured_briefing(st.session_state["rx_analysis"], prefix="rx", skip_rule_ids=rx_rf_ids)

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

    # v1.4: 낱알 탭과 같은 이름의 접이식으로 통일 — 처방전 하단 수동 조회 영역
    with st.expander("🔗 식약처 원문 · 약학정보원(KPIC) 직접 조회", expanded=False):
        if rx_drugs:
            st.caption("각 약품 버튼을 누르면 약학정보원 상세 검색 결과가 새 창으로 바로 열립니다.")
            render_kpic_multi_buttons(rx_drugs)
            st.markdown("**🏛️ 식약처 의약품안전나라 약품별 원문**")
            for d_kw in rx_drugs:
                encoded_rx = urllib.parse.quote(d_kw)
                st.link_button(
                    f"🔗 식약처 의약품안전나라에서 '{d_kw}' 열기",
                    f"https://nedrug.mfds.go.kr/searchDrug?itemName={encoded_rx}",
                    use_container_width=True,
                )
        else:
            render_kpic_drug_button("")

    if rx_drugs:
        st.markdown("**🧾 입력값 요약**")
        st.caption(" · ".join(f"{i}. {d}" for i, d in enumerate(rx_drugs, start=1)))
        st.caption(f"🏷️ 앱 버전 {APP_VERSION} · 📅 식약처 낱알 DB 기준일 {PILL_DB_BASELINE_DATE} · 식약처 DB 조회 약품 {len(rx_drugs)}개")
    render_result_disclaimer()

# ------------------------------------------
# TAB 3: 부록 (서브 탭: 주의 • 경고 / 증상별 현장처치 / 테스트 · 특징 안내)
# ------------------------------------------
else:
    _cur_sub = st.session_state.get("appendix_subtab", APP_SUB_WARNING)
    if (
        st.session_state.get("_last_rendered_tab") != TAB_APPENDIX
        or st.session_state.get("_last_rendered_appendix_sub") != _cur_sub
    ):
        _scroll_nonce = int(st.session_state.get("_scroll_nonce", 0)) + 1
        st.session_state["_scroll_nonce"] = _scroll_nonce
        st.session_state["_last_rendered_appendix_sub"] = _cur_sub
        components.html(
            f"""
            <!-- scroll-top:{_scroll_nonce} -->
            <script>
            (function() {{
              function goTop() {{
                try {{
                  const pDoc = window.parent.document;
                  [
                    'section[data-testid="stMain"]',
                    '[data-testid="stMain"]',
                    '[data-testid="stAppViewContainer"]',
                    'section.main',
                    '.main'
                  ].forEach(function(sel) {{
                    var el = pDoc.querySelector(sel);
                    if (el) {{
                      el.scrollTop = 0;
                      if (el.scrollTo) el.scrollTo({{ top: 0, left: 0, behavior: "instant" }});
                    }}
                  }});
                  if (pDoc.body) pDoc.body.scrollTop = 0;
                  if (pDoc.documentElement) pDoc.documentElement.scrollTop = 0;
                  window.parent.scrollTo({{ top: 0, left: 0, behavior: "instant" }});
                }} catch (e) {{}}
              }}
              goTop();
              requestAnimationFrame(goTop);
              setTimeout(goTop, 60);
              setTimeout(goTop, 180);
              setTimeout(goTop, 350);
            }})();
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
            placeholder="예: 실데나필, 팔팔정, 아스피린, 저혈당, 서맥, 졸피뎀",
        ).strip().lower()

        def _expand_q_terms(q: str) -> list[str]:
            if not q:
                return []
            terms = [q]
            compact = re.sub(r"\s+", "", q)
            if compact and compact not in terms:
                terms.append(compact)
            root = compact
            for _ in range(3):
                nxt = re.sub(
                    r"(?:\d+(?:\.\d+)?\s*(?:mg|g|ml|mcg|밀리그램|밀리그람|마이크로그램)|필름코팅정|구강붕해정|연질캡슐|경질캡슐|서방정|캡슐|시럽|주사|정|액|약)$",
                    "",
                    root,
                    flags=re.IGNORECASE,
                ).strip()
                if nxt and nxt != root and len(nxt) >= 2:
                    if nxt not in terms:
                        terms.append(nxt)
                    root = nxt
                else:
                    break
            return sorted(terms, key=len, reverse=True)

        app_terms = _expand_q_terms(app_query)

        if app_query and solo_only:
            st.session_state["appendix_solo_only"] = False
            solo_only = False

        matched_rules = []
        for r in REDFLAG_RULES:
            if focus_id and solo_only:
                if r["id"] == focus_id:
                    matched_rules.append(r)
                continue

            if not app_terms:
                matched_rules.append(r)
            else:
                searchable = " ".join([
                    r["title"],
                    r["warning"],
                    r["guideline"],
                    r.get("sample_imprint", ""),
                    " ".join(r["keywords"]),
                ]).lower()
                if any(term in searchable for term in app_terms):
                    matched_rules.append(r)

        if focus_id and not solo_only and matched_rules:
            matched_rules.sort(key=lambda x: 0 if x["id"] == focus_id else 1)

        if not matched_rules:
            st.warning(f"'{app_query}'에 해당하는 주의 • 경고 항목이 없습니다.")
        else:
            _short_warn = {
                "ntg_contra": "흉통 시에도 NTG 설하투여 절대 금기 (치명적 저혈압 유발)",
                "bleeding_risk": "경미한 두부외상·낙상에도 두개내 출혈 위험 — 상급병원 이송 고려",
                "hypoglycemia": "의식저하·식은땀 시 즉시 혈당 측정 (성인 70 / 소아 60 미만 포도당)",
                "intoxication_sedation": "과다복용 의심 시 기도개방·산소투여 · 잔여 알약·약봉투 지참",
                "cardio_hypotension": "어지럼·실신 시 기립성 저혈압·서맥 확인 · 낙상 2차 손상 주의",
            }
            for idx, r in enumerate(matched_rules, start=1):
                is_focused = (r["id"] == focus_id)
                should_expand = True if (is_focused or bool(app_query)) else False
                sev_cls = f"sev-{r.get('severity', 'danger')}"
                short_line = _short_warn.get(r["id"], r["warning"])

                st.markdown(
                    f"""
                    <div class="med-card {sev_cls}">
                      <div class="med-card-title">{idx}. {r['title']}</div>
                      <div class="med-card-body" style="margin-top: 4px;">{html.escape(short_line)}</div>
                    </div>
                    """,
                    unsafe_allow_html=True,
                )

                with st.expander("📖 상세 지침 · 대표 각인 · 키워드 보기", expanded=should_expand):
                    def _hl_txt(txt: str, terms: list[str]) -> str:
                        esc = html.escape(str(txt))
                        if not terms:
                            return esc
                        pat = re.compile("|".join(re.escape(html.escape(t)) for t in terms), re.IGNORECASE)
                        return pat.sub(
                            lambda m: f"<mark style='background-color:#FACC15; color:#111827; padding:0 3px; border-radius:3px; font-weight:800;'>{m.group(0)}</mark>",
                            esc,
                        )

                    st.markdown(f"**핵심 주의:** {_hl_txt(r['warning'], app_terms)}", unsafe_allow_html=True)
                    kw_badges = " ".join([
                        (
                            f"<span style='display:inline-block; background-color:rgba(250,204,21,0.22); color:#FDE047; "
                            f"border:1.5px solid #FACC15; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:800; margin:3px 4px 2px 0;'>{html.escape(kw)}</span>"
                        )
                        if (app_terms and any(t in kw.lower() for t in app_terms))
                        else (
                            f"<span style='display:inline-block; background-color:rgba(37,99,235,0.14); color:#60A5FA; "
                            f"border:1px solid rgba(96,165,250,0.35); border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>{html.escape(kw)}</span>"
                        )
                        for kw in r["keywords"]
                    ])
                    excl_html = ""
                    if r.get("exclude"):
                        excl_txt = ", ".join(r["exclude"])
                        excl_html = (
                            f"<div style='opacity:0.78; font-size:12px; margin-top:6px;'>"
                            f"※ 오탐 방지 제외 품목: {html.escape(excl_txt)}</div>"
                        )

                    st.markdown(f"**📖 근거 지침:** {_hl_txt(r['guideline'], app_terms)}", unsafe_allow_html=True)
                    st.markdown(f"**💊 대표 각인 예시:** {_hl_txt(r.get('sample_imprint', '-'), app_terms)}", unsafe_allow_html=True)
                    st.markdown("**등록된 성분 · 제품명 · 약효분류 키워드:**")
                    st.markdown(kw_badges, unsafe_allow_html=True)
                    if excl_html:
                        st.markdown(excl_html, unsafe_allow_html=True)

    # 부록 ②: 증상별 현장처치 (수액 · 산소 · 지혈 · 저혈당 · 흉통 · 경련 · 중독)
    elif sub_tab == APP_SUB_TREATMENT:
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
                    def _hl_tx(txt: str, q: str) -> str:
                        esc = html.escape(str(txt))
                        if not q:
                            return esc
                        pat = re.compile(re.escape(html.escape(q)), re.IGNORECASE)
                        return pat.sub(
                            lambda m: f"<mark style='background-color:#FACC15; color:#111827; padding:0 3px; border-radius:3px; font-weight:800;'>{m.group(0)}</mark>",
                            esc,
                        )

                    for act in t["actions"]:
                        st.markdown(f"• {_hl_tx(act, tx_query)}", unsafe_allow_html=True)
                    st.markdown(f"**📖 {_hl_tx(t['guideline'], tx_query)}**", unsafe_allow_html=True)
                    tags_html = " ".join([
                        (
                            f"<span style='display:inline-block; background-color:rgba(250,204,21,0.22); color:#FDE047; "
                            f"border:1.5px solid #FACC15; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:800; margin:3px 4px 2px 0;'>#{html.escape(tg)}</span>"
                        )
                        if (tx_query and tx_query in tg.lower())
                        else (
                            f"<span style='display:inline-block; background-color:rgba(37,99,235,0.14); color:#60A5FA; "
                            f"border:1px solid rgba(96,165,250,0.35); border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>#{html.escape(tg)}</span>"
                        )
                        for tg in t["tags"]
                    ])
                    st.markdown(tags_html, unsafe_allow_html=True)

    # 부록 ③: 테스트 · 특징 안내 (시범 테스트 및 설문 평가용)
    else:
        st.subheader("🧪 테스트 · 앱 특징 안내")
        st.info(
            f"🏷️ 현재 버전 **{APP_VERSION}**은 서내 설문조사 및 시범 테스트용 버전입니다. "
            "테스트 중에도 실제 환자 복약·처치 확정은 반드시 의약품 포장·처방전·성분 표기로 최종 확인해 주세요."
        )

        with st.container(border=True):
            st.markdown("#### 💡 개발 배경 및 목적")
            st.markdown(
                "- **현장 문제 해결**: DI(약물중독)·다중 투약 현장에서 흩어진 낱알과 약봉투를 약학정보원에 일일이 검색하느라 발생하는 **초기 처치 시간 지체**를 줄이기 위해 구급대원이 직접 기획·구현\n"
                "- **환각 억제 분업 설계**: 생성형 AI의 단독 추정에 의존하지 않고, **AI(각인·외형 판독) + 식약처 공공 DB(25,551건) + 2023 현장응급처치 표준지침**을 결합한 현장 의사결정 보조 도구\n"
                "- **골든타임 · 안전 확보**: 약물 식별과 동시에 고위험 금기·중독 경고를 연결해, 대원의 판단 속도와 현장 안전을 함께 제고"
            )

        with st.container(border=True):
            st.markdown("#### ✨ 핵심 특징 5가지")
            st.markdown(
                "- **① 즉시 검색 · DB 분업**: 이름·사진 모두 내장 **식약처 25,551건 DB**로 **0.06초** 조회\n"
                "- **② 오독 보정 · 2색 캡슐**: 유사문자 보정, 주·보조색 2칸 + 저확신 시 자동 3회 재판독\n"
                "- **③ 2023 표준지침 경고**: 5대 고위험 약물 상단 경고·지침 연결 + 부록 하이라이트\n"
                "- **④ 개인정보 가림 · 오프라인**: 전송 전 상단 픽셀 가림(기본 20%) + DB 단독 검색 지원\n"
                "- **⑤ 확신도 배지 · 후보 비교**: 1순위 단정 없이 후보를 나란히 보여 용량 오인 방지"
            )

        with st.container(border=True):
            st.markdown("#### 📊 자체 검증 결과 (상세)")
            st.markdown(
                "**1) 식약처 DB 전수 · 우선순위 검증 (고유 시그니처 16,031건)**\n"
                "- **1순위 다빈용 등급 (13,182건)**: 1순위 일치 **96.0%** · 20건 내 포함 **99.8%** · 후보 0건 **0건**\n"
                "- **2순위 포함 누적 (16,031건)**: 합산 1순위 일치 **95.6%** *(AI가 각인을 정확히 읽었을 때의 검색 상한)*\n"
                "- **확인된 한계 · 보완**: 같은 성분·다른 용량(10↔20mg 등) 14건과 로고('마크') 각인 약(실패율 18.6%)은 1순위 단정 금지·후보 나란히 표시·포장 재확인 고지로 방어\n\n"
                "**2) 제형별 실제 사진 테스트 (16컷 · 라이브 기준)**\n"
                "- 정제·경질·연질캡슐·분할선(록소닌)·원형 곡선 각인(크레스토) 등 **15/16 1순위 정답**\n"
                "- 가림 겹침 1건 및 무지 면 오독(`CLO75`)·십자홈 오인 사례는 **v1.3(낱알 기본 가림 0%·분할선 '모름' 필터 제외)**에서 보완 완료\n\n"
                "**3) 처리 속도 · 3사 AI 교차 검증**\n"
                "- **처리 속도 실측**: 일반 1회 판독 평균 **약 3.1초**(DB 매칭 0.06초) · 저확신 3회 재판독 시 **약 6.5~7.8초**\n"
                "- **3사 교차 검증**: 고난도 3정(양면·분할선·곡선 각인)에 **Gemini · ChatGPT · Claude 모두 정답 판독** → 추후 본부 자체·국산 AI 엔진으로 교체 가능"
            )

        with st.container(border=True):
            st.markdown("#### 📸 시연 · 테스트 이미지 예시 & 바로 실행")
            st.caption("실제 촬영 시 아래처럼 낱알 1정(각인이 보이게)을 올려서 판독합니다. 아래 시연 버튼을 누르면 입력·매칭 결과를 바로 체험할 수 있어요.")
            _ex_t = find_db_sample_item(["타이레놀정500"])
            _ex_v = find_db_sample_item(["비아그라정50", "팔팔정50"])
            _ex_c1, _ex_c2 = st.columns(2)
            with _ex_c1:
                if _ex_t and _ex_t.get("ITEM_IMAGE"):
                    st.image(_ex_t["ITEM_IMAGE"], caption="예시 ① 타이레놀정500 (앞 TYLENOL · 뒤 500)", use_container_width=True)
            with _ex_c2:
                if _ex_v and _ex_v.get("ITEM_IMAGE"):
                    st.image(_ex_v["ITEM_IMAGE"], caption="예시 ② 비아그라정50 (앞 VGR 50 · 뒤 PFIZER)", use_container_width=True)

            _sc1, _sc2, _sc3 = st.columns(3)
            with _sc1:
                st.button("시연① 타이레놀", key="appx_s1", on_click=apply_sample_tylenol, use_container_width=True)
            with _sc2:
                st.button("시연② 흉통 금기약", key="appx_s2", on_click=apply_sample_viagra, use_container_width=True)
            with _sc3:
                st.button("시연③ 다중 처방전", key="appx_s3", on_click=apply_sample_rx, use_container_width=True)

            st.markdown("##### 📷 실제 알약 사진으로 바로 판독 체험")
            st.caption("실물 약이 없어도 아래 버튼을 누르면 테스트 사진이 `💊 낱알 1정` 화면에 바로 올라갑니다.")
            if st.session_state.get("_sample_photo_err"):
                st.warning(st.session_state.get("_sample_photo_err"))
            _sp1, _sp2, _sp3 = st.columns(3)
            with _sp1:
                st.button(
                    "📸 플라빅스75 (출혈경고)",
                    key="appx_sp1",
                    on_click=apply_sample_photo,
                    args=("01_plavix75.jpg",),
                    use_container_width=True,
                )
            with _sp2:
                st.button(
                    "📸 록소닌 (분할선)",
                    key="appx_sp2",
                    on_click=apply_sample_photo,
                    args=("07_loxonin_split.jpg",),
                    use_container_width=True,
                )
            with _sp3:
                st.button(
                    "📸 크레스토10 (곡선각인)",
                    key="appx_sp3",
                    on_click=apply_sample_photo,
                    args=("08_crestor10_curved.jpg",),
                    use_container_width=True,
                )

st.session_state["_last_rendered_tab"] = selected_tab
