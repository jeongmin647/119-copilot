# -*- coding: utf-8 -*-
"""119 약물스캔 — CSS · 공통 카드/배지/칩 셀렉터 · 업로드/가림 UI · AI 판독 카드 · 부록 탭 UI 헬퍼.

의존: guidelines_data, pill_db, rx_guard, gemini_client. (app.py를 import하지 않는다)
"""
import hashlib
import html
import inspect
import io
import re
import time

import streamlit as st
import streamlit.components.v1 as components

from gemini_client import apply_privacy_mask, detect_pill_mask_overlap, local_privacy_ocr_check
from guidelines_data import (
    APP_SUB_OPTIONS,
    APP_SUB_TREATMENT,
    APP_SUB_WARNING,
    APP_VERSION,
    LINE_UNKNOWN,
    MODE_POUCH_PILL,
    MODE_SINGLE_PILL,
    NAV_APPENDIX,
    NAV_OPTIONS,
    NAV_POUCH,
    NAV_RX,
    NAV_SINGLE,
    PRIVACY_MASK_DEFAULT_PCT,
    PRIVACY_MASK_MODE_BLACK,
    PRIVACY_MASK_MODES,
    REDFLAG_RULES,
    RESULT_DISCLAIMER,
    SYMPTOM_TREATMENTS,
    TAB_APPENDIX,
    TAB_PILL,
    TAB_RX,
    match_guideline_rule_id,
)
from pill_db import find_db_sample_item

# ==========================================
# 글로벌 UI / 디자인 커스텀 CSS (시스템 테마 자동 추종 + 야간 눈부심 방지)
# ==========================================
GLOBAL_CSS_HTML = """
    <style>
      /* =====================================================================
         119 약물스캔 v2.0 (A안) — 차분한 네이비 · v1.4-T 보기 편한 리듬 복원
         캔버스 #F5F7FB · 카드 #FFFFFF + 14px 라운드 · 소프트 그림자
         메인: 차분한 네이비 #1E3A8A → 블루 #2563EB · 고위험 경고: 119 레드 #DC2626
         ===================================================================== */
      @import url('https://cdn.jsdelivr.net/gh/orioncactus/pretendard@v1.3.9/dist/web/variable/pretendardvariable-dynamic-subset.css');

      :root {
        --navy: #1E3A8A;
        --navy-dark: #1D4ED8;
        --navy-deep: #172554;
        --blue: #2563EB;
        --blue-bright: #3B82F6;
        --blue-soft: #EFF6FF;
        --blue-border: #BFDBFE;
        --bg: #F5F7FB;
        --surface: #FFFFFF;
        --line: #E2E8F0;
        --line-strong: #CBD5E1;
        --ink: #0F172A;
        --ink-2: #475569;
        --ink-3: #94A3B8;
        --red: #DC2626;
        --red-dark: #B91C1C;
        --red-soft: #FEF2F2;
        --track: #EEF2F7;
      }

      /* 1. Streamlit 기본 메뉴 · 툴바 · 헤더 · 푸터 숨김 */
      #MainMenu, footer, header[data-testid="stHeader"], [data-testid="stToolbar"],
      [data-testid="stDecoration"], [data-testid="stStatusWidget"] {
        visibility: hidden !important;
        display: none !important;
      }

      /* 2. 캔버스 · Pretendard · 타이포그래피 (v1.4-T 큰 제목 리듬) */
      html, body, .stApp, [data-testid="stAppViewContainer"], [data-testid="stMain"] {
        background: linear-gradient(180deg, #F8FAFC 0%, #EEF2F9 100%) !important;
        background-color: #F5F7FB !important;
        color: #0F172A;
      }
      html, body, .stApp, .stApp button, .stApp input, .stApp textarea, .stApp select,
      [data-testid="stMarkdownContainer"], [data-testid="stCaptionContainer"],
      .ai-read-card, .med-card, .home-card {
        font-family: "Pretendard Variable", Pretendard, -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Malgun Gothic", "Noto Sans KR", sans-serif !important;
      }
      .stApp {
        font-variant-numeric: tabular-nums;
        letter-spacing: -0.005em;
      }
      [data-testid="stMarkdownContainer"] {
        color: #0F172A;
        letter-spacing: -0.005em;
      }
      .stApp h1, .stApp h2, .stApp h3, .stApp h4 {
        color: #0F172A;
        letter-spacing: -0.025em;
      }
      [data-testid="stMarkdownContainer"] h1,
      [data-testid="stHeading"] h1 {
        font-size: 2.5rem !important;
        font-weight: 800 !important;
        letter-spacing: -0.03em !important;
        line-height: 1.22 !important;
        margin: 0 0 4px 0 !important;
        padding: 0 !important;
      }
      [data-testid="stHeading"] h1, [data-testid="stHeading"] h2, [data-testid="stHeading"] h3 {
        color: #0F172A;
        letter-spacing: -0.025em;
      }
      [data-testid="stMarkdownContainer"] h2 {
        font-size: 1.35rem !important;
        font-weight: 800 !important;
        letter-spacing: -0.02em !important;
        line-height: 1.3 !important;
      }
      [data-testid="stMarkdownContainer"] h3 {
        font-size: 1.12rem !important;
        font-weight: 800 !important;
        letter-spacing: -0.02em !important;
        line-height: 1.35 !important;
      }
      [data-testid="stMarkdownContainer"] h4 {
        font-size: 1.08rem !important;
        font-weight: 800 !important;
        letter-spacing: -0.02em !important;
        line-height: 1.38 !important;
        color: #1E3A8A !important;
      }
      [data-testid="stMarkdownContainer"] p { margin-bottom: 0.4rem; }
      [data-testid="stCaptionContainer"], [data-testid="stCaptionContainer"] p {
        color: #475569 !important;
        font-size: 12.8px !important;
        line-height: 1.55 !important;
      }
      p, div, span, label, button, li {
        word-break: keep-all;
        overflow-wrap: break-word;
      }

      /* 3. 넉넉한 레이아웃 여백 — v1.4-T 상단 여백 리듬 복원 */
      .block-container, [data-testid="stMainBlockContainer"] {
        padding-top: 3.0rem !important;
        padding-bottom: 96px !important;
        max-width: 760px;
      }
      [data-testid="stVerticalBlock"] { gap: 0.85rem !important; }
      @media (max-width: 640px) {
        .block-container, [data-testid="stMainBlockContainer"] {
          padding-top: 1.9rem !important;
          padding-left: 0.95rem !important;
          padding-right: 0.95rem !important;
          padding-bottom: 88px !important;
        }
        [data-testid="stMarkdownContainer"] h1,
        [data-testid="stHeading"] h1 { font-size: 2.15rem !important; }
      }

      /* 4. 버튼 — 차분한 네이비→블루 그라데이션(주요 실행), 보조는 화이트 + 헤어라인 */
      div.stButton button, div[data-testid="stButton"] button,
      a.stLinkButton, [data-testid="stLinkButton"] a, [data-testid="stLinkButton"] button {
        font-family: inherit !important;
        border-radius: 11px !important;
        min-height: 46px !important;
        font-size: 14.5px !important;
        font-weight: 700 !important;
        letter-spacing: -0.01em;
        box-shadow: none;
        transition: background-color 0.14s ease, border-color 0.14s ease, color 0.14s ease,
                    transform 0.12s ease, box-shadow 0.12s ease;
      }
      div.stButton button[kind="primary"], div[data-testid="stButton"] button[kind="primary"],
      button[data-testid="stBaseButton-primary"] {
        background: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        background-image: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        color: #FFFFFF !important;
        border: 1px solid #1E3A8A !important;
        min-height: 48px !important;
        font-size: 15px !important;
        font-weight: 800 !important;
        box-shadow: 0 4px 12px rgba(30, 58, 138, 0.24) !important;
      }
      div.stButton button[kind="primary"] p, div.stButton button[kind="primary"] span,
      div.stButton button[kind="primary"] [data-testid="stMarkdownContainer"],
      div[data-testid="stButton"] button[kind="primary"] p, div[data-testid="stButton"] button[kind="primary"] span,
      div[data-testid="stButton"] button[kind="primary"] [data-testid="stMarkdownContainer"],
      button[data-testid="stBaseButton-primary"] p, button[data-testid="stBaseButton-primary"] span,
      button[data-testid="stBaseButton-primary"] [data-testid="stMarkdownContainer"] {
        color: #FFFFFF !important;
        font-weight: 800 !important;
      }
      div.stButton button[kind="primary"]:hover, div[data-testid="stButton"] button[kind="primary"]:hover,
      button[data-testid="stBaseButton-primary"]:hover {
        background: linear-gradient(135deg, #1E3A8A 0%, #1D4ED8 100%) !important;
        background-image: linear-gradient(135deg, #1E3A8A 0%, #1D4ED8 100%) !important;
        border-color: #1E3A8A !important;
        transform: translateY(-1px) !important;
        box-shadow: 0 6px 16px rgba(30, 58, 138, 0.34) !important;
      }
      div.stButton button[kind="primary"]:active, div[data-testid="stButton"] button[kind="primary"]:active,
      button[data-testid="stBaseButton-primary"]:active {
        background: linear-gradient(135deg, #172554 0%, #1E40AF 100%) !important;
        background-image: linear-gradient(135deg, #172554 0%, #1E40AF 100%) !important;
        transform: translateY(0) !important;
        box-shadow: 0 2px 6px rgba(30, 58, 138, 0.28) !important;
      }
      div.stButton button[kind="primary"]:focus-visible, div[data-testid="stButton"] button[kind="primary"]:focus-visible,
      button[data-testid="stBaseButton-primary"]:focus-visible {
        outline: 2px solid #2563EB !important;
        outline-offset: 2px !important;
      }
      div.stButton button[kind="secondary"], div[data-testid="stButton"] button[kind="secondary"],
      button[data-testid="stBaseButton-secondary"],
      a.stLinkButton, [data-testid="stLinkButton"] a, [data-testid="stLinkButton"] button {
        background: #FFFFFF !important;
        color: #1E3A8A !important;
        border: 1px solid #CBD5E1 !important;
        font-weight: 700 !important;
        min-height: 44px !important;
      }
      div.stButton button[kind="secondary"] p, div[data-testid="stButton"] button[kind="secondary"] p,
      button[data-testid="stBaseButton-secondary"] p {
        color: #1E3A8A !important;
        font-weight: 700 !important;
      }
      div.stButton button[kind="secondary"]:hover, div[data-testid="stButton"] button[kind="secondary"]:hover,
      button[data-testid="stBaseButton-secondary"]:hover {
        background: #EFF6FF !important;
        border-color: #93C5FD !important;
      }
      div.stButton button:disabled, div[data-testid="stButton"] button:disabled {
        background: #F1F5F9 !important;
        color: #94A3B8 !important;
        border-color: #E2E8F0 !important;
        box-shadow: none !important;
        transform: none !important;
      }
      div.stButton button:disabled p, div[data-testid="stButton"] button:disabled p {
        color: #94A3B8 !important;
      }

      /* 5. 카드 서피스 — v1.4-T 은은한 그라데이션 질감 + 소프트 그림자 */
      div[data-testid="stVerticalBlock"][class*="st-key-ems-card-"],
      div[data-testid="stVerticalBlockBorderWrapper"][class*="st-key-ems-card-"] {
        background: linear-gradient(180deg, #FFFFFF 0%, #F8FAFC 100%) !important;
        border: 1px solid #E2E8F0 !important;
        border-radius: 14px !important;
        box-shadow: 0 4px 14px rgba(15, 23, 42, 0.06) !important;
        padding: 16px 16px !important;
        gap: 0.75rem !important;
      }
      div[data-testid="stVerticalBlockBorderWrapper"]:not([class*="st-key-"]) {
        border-radius: 14px !important;
        box-shadow: 0 2px 10px rgba(15, 23, 42, 0.05) !important;
      }

      /* 6. 가로 라디오 → 세그먼트 컨트롤 (선택 탭 차분한 네이비 #1E3A8A) */
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] {
        gap: 4px !important;
        background: #EEF2F7 !important;
        padding: 4px !important;
        border: 1px solid #E2E8F0 !important;
        border-radius: 12px !important;
        flex-wrap: wrap !important;
        align-items: stretch !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > div,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label {
        flex: 1 1 auto !important;
        min-width: fit-content !important;
        display: flex !important;
        margin: 0 !important;
        border-radius: 9px !important;
        background: transparent !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > div > label,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label {
        flex: 1 1 auto !important;
        width: 100% !important;
        display: flex !important;
        justify-content: center !important;
        align-items: center !important;
        min-height: 40px !important;
        padding: 7px 10px !important;
        border-radius: 9px !important;
        margin: 0 !important;
        font-weight: 700 !important;
        color: #475569 !important;
        cursor: pointer !important;
        transition: background-color 0.15s ease, color 0.15s ease !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label [data-testid="stMarkdownContainer"] {
        color: inherit !important;
        font-size: 13px !important;
        font-weight: 700 !important;
        margin: 0 !important;
        line-height: 1.25 !important;
      }
      /* 라디오 원형 점 제거 — 텍스트만 남기는 세그먼트 탭 */
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label > div > div:first-child,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label > div:first-child {
        display: none !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > div[data-selected="true"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-selected="true"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-checked="true"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) {
        background: #1E3A8A !important;
        color: #FFFFFF !important;
        box-shadow: 0 2px 6px rgba(30, 58, 138, 0.28) !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label[data-selected="true"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-checked="true"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) {
        color: #FFFFFF !important;
      }
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > div[data-selected="true"] label p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label[data-selected="true"] p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-checked="true"] p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > div[data-selected="true"] label [data-testid="stMarkdownContainer"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label[data-selected="true"] [data-testid="stMarkdownContainer"] {
        color: #FFFFFF !important;
        font-weight: 800 !important;
      }

      /* 7. 상단 슬림 내비게이션 바 (🏠 처음으로 + 통합 4탭 세그먼트) */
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
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div.stButton button,
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div[data-testid="stButton"] button {
        min-height: 44px !important;
        height: 44px !important;
        padding: 0 12px !important;
        font-size: 13px !important;
        border-radius: 12px !important;
        white-space: nowrap !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child {
        flex: 1 1 auto !important;
        width: 100% !important;
        min-width: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child div.stRadio,
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child div[data-testid="stRadio"],
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:last-child div.stRadio > div {
        width: 100% !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] {
        width: 100% !important;
        min-height: 44px !important;
        flex-direction: row !important;
        flex-wrap: wrap !important;
        gap: 4px !important;
        padding: 3px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > div,
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
        flex: 1 1 auto !important;
        min-width: fit-content !important;
        margin: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > div > label,
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
        min-height: 36px !important;
        padding: 7px 12px !important;
        white-space: nowrap !important;
        font-size: 13px !important;
        line-height: 1.2 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] label p,
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] label [data-testid="stMarkdownContainer"] {
        white-space: nowrap !important;
        overflow: visible !important;
        text-overflow: clip !important;
        font-size: 13px !important;
      }
      @media (max-width: 480px) {
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child {
          flex: 0 0 110px !important;
          width: 110px !important;
          min-width: 110px !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div.stButton button,
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) > div[data-testid="stColumn"]:first-child div[data-testid="stButton"] button {
          min-height: 40px !important;
          height: 40px !important;
          padding: 0 6px !important;
          font-size: 12.5px !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > div,
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
          flex: 1 1 calc(50% - 4px) !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > div > label,
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label {
          font-size: 12.5px !important;
          padding: 6px 4px !important;
        }
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] label p,
        div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] label [data-testid="stMarkdownContainer"] {
          font-size: 12.5px !important;
        }
      }
      .slim-nav-anchor {
        display: none !important;
      }

      /* 8. 파일 업로더 — 블루 톤 드롭존 (v1.4-T) */
      [data-testid="stFileUploaderDropzone"] {
        border: 2px dashed rgba(37, 99, 235, 0.45) !important;
        border-radius: 14px !important;
        padding: 16px 12px !important;
        background: rgba(37, 99, 235, 0.04) !important;
      }
      [data-testid="stFileUploaderDropzone"]:hover {
        border-color: rgba(37, 99, 235, 0.70) !important;
      }
      [data-testid="stFileUploaderDropzone"] button {
        border-radius: 9px !important;
        border: 1px solid #BFDBFE !important;
        background: #FFFFFF !important;
        color: #1E3A8A !important;
        font-weight: 700 !important;
        padding: 6px 14px !important;
        box-shadow: none !important;
      }
      [data-testid="stFileUploaderDropzoneInstructions"] div,
      [data-testid="stFileUploaderDropzoneInstructions"] span,
      [data-testid="stFileUploaderDropzone"] small {
        color: #475569 !important;
      }

      /* 9. 입력칸 · 이미지 · 코드 · 접이식 · 알림 */
      [data-testid="stTextInputRootElement"] {
        background: #FFFFFF !important;
        border: 1px solid #CBD5E1 !important;
        border-radius: 10px !important;
        box-shadow: none !important;
        min-height: 46px !important;
      }
      [data-testid="stTextInputRootElement"]:focus-within {
        border-color: #2563EB !important;
        box-shadow: 0 0 0 2px rgba(37, 99, 235, 0.22) !important;
      }
      [data-testid="stTextInputField"] {
        color: #0F172A !important;
        -webkit-text-fill-color: #0F172A !important;
        background: transparent !important;
        font-size: 14.5px !important;
      }
      [data-testid="stTextInputField"]::placeholder {
        color: #94A3B8 !important;
        -webkit-text-fill-color: #94A3B8 !important;
      }
      [data-testid="stWidgetLabel"] p, [data-testid="stWidgetLabel"] [data-testid="stMarkdownContainer"] {
        color: #334155 !important;
        font-size: 13px !important;
        font-weight: 700 !important;
      }
      div[data-baseweb="input"], div[data-baseweb="textarea"], div[data-baseweb="base-input"] {
        background-color: #FFFFFF !important;
        border-radius: 10px !important;
      }
      div[data-baseweb="input"] {
        border: 1px solid #CBD5E1 !important;
      }
      div[data-baseweb="input"]:focus-within {
        border-color: #2563EB !important;
        box-shadow: 0 0 0 2px rgba(37, 99, 235, 0.22) !important;
      }
      div[data-baseweb="input"] input, div[data-baseweb="textarea"] textarea {
        color: #0F172A !important;
        -webkit-text-fill-color: #0F172A !important;
        font-size: 14.5px !important;
        background: transparent !important;
      }
      div[data-baseweb="input"] input::placeholder, div[data-baseweb="textarea"] textarea::placeholder {
        color: #94A3B8 !important;
        -webkit-text-fill-color: #94A3B8 !important;
      }
      .stTextInput label p, [data-testid="stTextInput"] label p {
        color: #1E3A8A !important;
        font-size: 13.5px !important;
        font-weight: 700 !important;
      }
      [data-testid="stImage"] img {
        border-radius: 10px !important;
        border: 1px solid #E2E8F0 !important;
      }
      [data-testid="stImageCaption"], [data-testid="stImageCaption"] * {
        color: #475569 !important;
        font-size: 12px !important;
        line-height: 1.45 !important;
      }
      [data-testid="stCode"], [data-testid="stCode"] pre {
        background: #F1F5F9 !important;
        border-radius: 8px !important;
      }
      [data-testid="stCode"], [data-testid="stCode"] pre,
      [data-testid="stCode"] code, [data-testid="stCode"] span {
        color: #0F172A !important;
      }
      pre, code, [data-testid="stCode"] code {
        background: #F1F5F9 !important;
        color: #0F172A !important;
      }
      [data-testid="stExpander"] details {
        background: #FFFFFF !important;
        border: 1px solid #E2E8F0 !important;
        border-radius: 12px !important;
      }
      [data-testid="stExpander"] summary,
      [data-testid="stExpander"] details > summary,
      [data-testid="stExpander"] details[open] > summary,
      [data-testid="stExpander"] summary:focus,
      [data-testid="stExpander"] summary:active {
        background: #FFFFFF !important;
        color: #1E3A8A !important;
        font-weight: 700 !important;
      }
      [data-testid="stExpander"] summary p,
      [data-testid="stExpander"] summary span,
      [data-testid="stExpander"] summary svg {
        color: #1E3A8A !important;
        font-weight: 700 !important;
      }
      [data-testid="stExpander"] summary:hover,
      [data-testid="stExpander"] details[open] > summary:hover {
        background: #EFF6FF !important;
      }
      [data-testid="stExpanderDetails"] {
        background: #FFFFFF !important;
        color: #0F172A !important;
      }
      /* 알림(정보/주의/오류/성공) — 색 배경 위에서도 고대비 유지 */
      [data-testid="stAlertContainer"] {
        border-radius: 12px !important;
        padding: 11px 13px !important;
        border: 1px solid transparent !important;
      }
      [data-testid="stAlertContainer"] p, [data-testid="stAlertContainer"] div,
      [data-testid="stAlertContainer"] span, [data-testid="stAlertContainer"] strong {
        color: inherit !important;
        font-family: "Pretendard Variable", "Pretendard", -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Noto Sans KR", sans-serif !important;
        font-size: 13.5px !important;
        line-height: 1.55 !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentInfo"]) {
        background: #EFF6FF !important;
        color: #1E3A8A !important;
        border-color: #BFDBFE !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentWarning"]) {
        background: #FFFBEB !important;
        color: #78350F !important;
        border-color: #FDE68A !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentError"]) {
        background: #FEF2F2 !important;
        color: #7F1D1D !important;
        border-color: #FECACA !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentSuccess"]) {
        background: #F0FDF4 !important;
        color: #166534 !important;
        border-color: #BBF7D0 !important;
      }
      [data-testid="stAlertContainer"] svg {
        color: inherit !important;
      }

      /* 10. 홈 화면 — v1.4-T 익숙한 카드 리듬 (중앙 정렬 · 넉넉한 여백) */
      .home-meta {
        font-size: 13px;
        font-weight: 600;
        color: #475569;
        letter-spacing: -0.005em;
        line-height: 1.5;
        margin: 2px 0 4px 0;
      }
      .home-meta b, .home-meta .home-meta-ver { color: #1E3A8A; font-weight: 800; }
      .home-meta .home-meta-dot { color: #CBD5E1; margin: 0 6px; }
      .home-card { padding: 6px 2px 2px 2px; text-align: center; }
      .home-card-icon-wrap {
        display: flex;
        justify-content: center;
        margin-bottom: 10px;
        color: #1E3A8A;
        line-height: 0;
      }
      .home-card-icon { width: 44px; height: 44px; display: block; }
      .home-card-title {
        font-size: 19px;
        font-weight: 800;
        letter-spacing: -0.02em;
        color: #0F172A;
        line-height: 1.32;
        margin-bottom: 6px;
      }
      .home-card-desc {
        font-size: 13px;
        font-weight: 500;
        color: #475569;
        line-height: 1.55;
        min-height: 3em;
      }
      .home-card-desc b { color: #1E3A8A; font-weight: 800; }
      .tag-ok { color: #059669; font-weight: 800; font-size: 13px; }
      .tag-warn { color: #DC2626; font-weight: 800; font-size: 13px; }
      .app-topbar {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 8px;
        padding: 4px 2px 10px 2px;
        border-bottom: 1px solid #E2E8F0;
      }
      .app-topbar-title { font-weight: 800; font-size: 16px; letter-spacing: -0.02em; color: #1E3A8A; }
      .app-topbar-meta { font-size: 11.5px; font-weight: 600; color: #64748B; white-space: nowrap; }
      @media (max-width: 480px) {
        .home-card-title { font-size: 18px; }
        .home-card-desc { font-size: 12.5px; }
        .home-card-icon { width: 40px; height: 40px; }
      }

      /* 토글 스위치 — 라이트 모드에서도 한눈에 보이도록 짙은 슬레이트 트랙 적용 (input이 first-child라 first-of-type/input+div 사용) */
      [data-testid="stCheckbox"] label > div:first-of-type,
      [data-testid="stCheckbox"] label > input + div {
        background-color: #334155 !important;
        border: 1px solid #1E293B !important;
      }
      [data-testid="stCheckbox"] label:has(input:checked) > div:first-of-type,
      [data-testid="stCheckbox"] label:has(input:checked) > input + div {
        background-color: #2563EB !important;
        border-color: #1D4ED8 !important;
      }
      [data-testid="stCheckbox"] label > div:first-of-type > div,
      [data-testid="stCheckbox"] label > input + div > div {
        background-color: #FFFFFF !important;
      }

      /* 11. 오프라인 모드 토글 행 · 경량 도움말 */
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) {
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        gap: 6px !important;
        margin: 2px 0 6px 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child {
        flex: 0 0 44px !important;
        width: 44px !important;
        min-width: 44px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child [data-testid="stElementContainer"]:has(.offline-toggle-anchor),
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child div:has(> .slim-nav-anchor),
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:first-child div:has(> .offline-toggle-anchor) {
        display: none !important;
        margin: 0 !important;
        padding: 0 !important;
        height: 0 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"] {
        display: flex !important;
        align-items: center !important;
        min-height: 30px !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) [data-testid="stCheckbox"],
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) [data-testid="stCheckbox"] > label,
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) [data-testid="stMarkdown"],
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) [data-testid="stMarkdownContainer"],
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) [data-testid="stMarkdownContainer"] p {
        display: inline-flex !important;
        align-items: center !important;
        min-height: 28px !important;
        height: 28px !important;
        line-height: 28px !important;
        margin: 0 !important;
        padding: 0 !important;
      }
      /* 라이트 모드에서 (?) 도움말 아이콘도 또렷하게 */
      [data-testid="stTooltipIcon"] svg,
      [data-testid="stTooltipHoverTarget"] svg {
        color: #475569 !important;
        stroke: #475569 !important;
        opacity: 1 !important;
      }
      /* (?) 툴팁 말풍선 안 글씨 — 어두운 배경 위에서 항상 밝은 흰색 유지 */
      [data-testid="stTooltipContent"],
      [data-testid="stTooltipContent"] [data-testid="stMarkdownContainer"],
      [data-testid="stTooltipContent"] p,
      [data-testid="stTooltipContent"] li,
      [data-testid="stTooltipContent"] strong,
      div[data-baseweb="tooltip"],
      div[data-baseweb="tooltip"] [data-testid="stMarkdownContainer"],
      div[data-baseweb="tooltip"] p,
      div[data-baseweb="tooltip"] li,
      div[data-baseweb="tooltip"] strong {
        background-color: #1E293B !important;
        color: #F8FAFC !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.offline-toggle-anchor) > div[data-testid="stColumn"]:last-child {
        flex: 1 1 auto !important;
        width: auto !important;
        min-width: 0 !important;
      }
      .offline-toggle-anchor { display: none !important; }
      .offline-toggle-label {
        font-size: 13.5px !important;
        font-weight: 700 !important;
        color: #1E3A8A;
        line-height: 1.35 !important;
      }
      details.lite-help { flex: 0 0 auto; margin-top: 2px; }
      details.lite-help > summary {
        list-style: none;
        cursor: pointer;
        display: inline-flex;
        align-items: center;
        justify-content: center;
        width: 18px;
        height: 18px;
        border-radius: 999px;
        border: 1px solid #93C5FD;
        color: #1E3A8A;
        font-size: 11px;
        font-weight: 800;
      }
      details.lite-help > summary::-webkit-details-marker { display: none; }
      details.lite-help > summary::marker { content: ""; }
      details.lite-help > .lite-help-body {
        margin-top: 4px;
        padding: 8px 10px;
        border-radius: 8px;
        background: #EFF6FF;
        border: 1px solid #BFDBFE;
        color: #1E3A8A;
        font-size: 12.5px;
        line-height: 1.5;
        white-space: pre-line;
      }

      /* 12. 조건 칩 · 빈 안내 (v1.4-T 블루 틴트) */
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
      .empty-guide {
        padding: 18px 14px;
        border-radius: 12px;
        border: 1.5px dashed #CBD5E1;
        background: #FFFFFF;
        color: #475569;
        text-align: center;
        font-size: 13.5px;
        line-height: 1.55;
      }

      /* 13. 식약처 DB 각인 표시 (v1.4-T 알약형 배지) */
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
        background: linear-gradient(180deg, #FFFFFF 0%, #F1F5F9 100%);
        border: 1.5px solid #CBD5E1;
        box-shadow: inset 0 -1px 2px rgba(0, 0, 0, 0.06), 0 1px 2px rgba(0, 0, 0, 0.04);
        color: #0F172A;
        font-size: 13px;
      }
      .imprint-side { font-size: 11px; font-weight: 800; color: #64748B; }
      .imprint-code {
        font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
        font-weight: 900;
        letter-spacing: 0.05em;
        color: #1E3A8A;
      }

      /* 14. 3단계 경고 · 부록 카드 (라이트 · 고대비) */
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
      .med-card-title { font-weight: 800; font-size: 15.5px; line-height: 1.35; letter-spacing: -0.01em; }
      .med-card-badge {
        flex-shrink: 0;
        color: #FFFFFF;
        font-size: 11px;
        font-weight: 800;
        padding: 2px 8px;
        border-radius: 999px;
      }
      .med-card-body { font-weight: 700; font-size: 13.8px; line-height: 1.52; }
      .med-card-guide { font-size: 12.5px; margin-top: 6px; font-weight: 600; }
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

      /* 15. 결과 확신도 배지 (고대비 · v1.4-T 크기) · 고정 고지문 */
      .conf-badge {
        display: inline-flex;
        align-items: center;
        padding: 9px 15px;
        border-radius: 12px;
        font-size: 15px;
        font-weight: 800;
        line-height: 1.35;
        letter-spacing: -0.01em;
        margin: 2px 0;
        box-shadow: 0 2px 8px rgba(0, 0, 0, 0.06);
        border: 1.5px solid transparent;
      }
      .conf-green {
        background: rgba(16, 185, 129, 0.14);
        color: #047857;
        border-color: rgba(16, 185, 129, 0.45);
      }
      .conf-amber {
        background: rgba(245, 158, 11, 0.16);
        color: #B45309;
        border-color: rgba(217, 119, 6, 0.50);
      }
      .conf-red {
        background: rgba(220, 38, 38, 0.12);
        color: #B91C1C;
        border-color: rgba(220, 38, 38, 0.45);
      }
      .result-disclaimer { font-size: 11.5px; line-height: 1.5; color: #64748B; margin: 2px 0; }

      /* 16. 외형 조건 칩 — 선택 시 블루(#2563EB) 강조 (v1.4-T) */
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stElementContainer"]:has(.visual-cond-anchor),
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stElementContainer"]:has(.visual-cond-anchor) {
        display: none !important;
        margin: 0 !important;
        padding: 0 !important;
        height: 0 !important;
      }
      .visual-cond-anchor { display: none !important; }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] {
        width: 100% !important;
        display: block !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] > div[role="radiogroup"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] > div[role="toolbar"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] > div[role="radiogroup"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] > div[role="toolbar"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual div[data-baseweb="button-group"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] {
        width: 100% !important;
        display: flex !important;
        flex-wrap: wrap !important;
        gap: 6px !important;
        padding: 4px 0 !important;
        margin: 0 !important;
        border: none !important;
        background: transparent !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual div[data-baseweb="button-group"] button,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button {
        display: inline-flex !important;
        align-items: center !important;
        justify-content: center !important;
        width: auto !important;
        border-radius: 999px !important;
        min-height: 38px !important;
        height: 38px !important;
        font-size: 13px !important;
        font-weight: 600 !important;
        line-height: 1 !important;
        padding: 0 14px !important;
        background: linear-gradient(180deg, #FFFFFF 0%, #F1F5F9 100%) !important;
        color: #334155 !important;
        border: 1px solid #CBD5E1 !important;
        box-shadow: inset 0 -1px 2px rgba(0, 0, 0, 0.04), 0 1px 2px rgba(0, 0, 0, 0.04) !important;
        transition: background-color 0.12s ease, border-color 0.12s ease, color 0.12s ease !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button p,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button p,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button [data-testid="stMarkdownContainer"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button [data-testid="stMarkdownContainer"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual div[data-baseweb="button-group"] button p,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button p {
        color: inherit !important;
        font-size: 13px !important;
        font-weight: inherit !important;
        line-height: 1 !important;
        margin: 0 !important;
        padding: 0 !important;
        display: flex !important;
        align-items: center !important;
        justify-content: center !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button:hover,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button:hover {
        background: #EFF6FF !important;
        border-color: #93C5FD !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[aria-checked="true"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-selected="true"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[kind="pillsActive"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-testid="stBaseButton-pillsActive"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[aria-checked="true"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-selected="true"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[kind="pillsActive"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-testid="stBaseButton-pillsActive"] {
        background: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        border-color: #1E3A8A !important;
        color: #FFFFFF !important;
        font-weight: 800 !important;
        box-shadow: 0 2px 8px rgba(30, 58, 138, 0.32) !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[aria-checked="true"] p,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-selected="true"] p,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[kind="pillsActive"] p,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[aria-checked="true"] [data-testid="stMarkdownContainer"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-selected="true"] [data-testid="stMarkdownContainer"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[kind="pillsActive"] [data-testid="stMarkdownContainer"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[aria-checked="true"] p,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-selected="true"] p,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[kind="pillsActive"] p,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-selected="true"] [data-testid="stMarkdownContainer"] {
        color: #FFFFFF !important;
        font-weight: 800 !important;
      }

      /* 17. AI 사진 판독 결과 카드 — 2열 키-밸류 그리드 (v1.4-T 블루 카드 톤) */
      .ai-read-card {
        background: #EFF6FF;
        border: 1px solid rgba(37, 99, 235, 0.26);
        border-left: 6px solid #2563EB;
        border-radius: 12px;
        padding: 12px 14px 10px 14px;
        margin: 4px 0 12px 0;
      }
      .ai-read-head {
        display: flex !important;
        align-items: center;
        justify-content: space-between;
        gap: 8px;
        flex-wrap: wrap;
        padding-bottom: 8px;
        margin-bottom: 2px;
        border-bottom: 1px solid rgba(37, 99, 235, 0.18);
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
        display: grid !important;
        grid-template-columns: 84px minmax(0, 1fr);
        column-gap: 10px;
        align-items: start;
        font-size: 13.5px;
        line-height: 1.55;
        padding: 6px 0;
        border-bottom: 1px solid rgba(37, 99, 235, 0.12);
      }
      .ai-read-row:last-of-type { border-bottom: none; }
      .ai-read-key {
        font-weight: 800;
        color: #1E3A8A;
        font-size: 12.5px;
        line-height: 1.6;
      }
      .ai-read-val {
        color: #1E3A8A;
        font-weight: 600;
        word-break: break-word;
      }
      .ai-read-meta {
        font-size: 11.8px;
        font-weight: 600;
        color: #1E3A8A;
        margin-top: 4px;
        padding-top: 8px;
        border-top: 1px solid rgba(37, 99, 235, 0.12);
        line-height: 1.5;
      }

      /* 18. 📦 다중 스캔 — 감지 알약 선택 버튼 가로 2열 컴팩트 그리드 */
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
      .st-key-pill-grid-2col div[data-testid="stButton"],
      .st-key-pill-grid-2col div.stButton button,
      .st-key-pill-grid-2col div[data-testid="stButton"] button {
        width: 100% !important;
      }
      .st-key-pill-grid-2col div.stButton button,
      .st-key-pill-grid-2col div[data-testid="stButton"] button {
        min-height: 44px !important;
        padding: 6px 8px !important;
        border-radius: 10px !important;
        font-size: 13px !important;
        font-weight: 700 !important;
        background: #FFFFFF !important;
        color: #1E3A8A !important;
        border: 1px solid #CBD5E1 !important;
        box-shadow: none !important;
        white-space: nowrap !important;
        overflow: hidden !important;
      }
      .st-key-pill-grid-2col div.stButton button:hover,
      .st-key-pill-grid-2col div[data-testid="stButton"] button:hover {
        background: #EFF6FF !important;
        border-color: #93C5FD !important;
      }
      .st-key-pill-grid-2col div.stButton button p,
      .st-key-pill-grid-2col div[data-testid="stButton"] button p,
      .st-key-pill-grid-2col div.stButton button [data-testid="stMarkdownContainer"],
      .st-key-pill-grid-2col div[data-testid="stButton"] button [data-testid="stMarkdownContainer"] {
        font-size: 13px !important;
        font-weight: 700 !important;
        color: #1E3A8A !important;
        white-space: nowrap !important;
        overflow: hidden !important;
        text-overflow: ellipsis !important;
        margin: 0 !important;
      }
    </style>
    """


DARK_MODE_CSS_HTML = """
    <style>
      :root {
        --bg: #0B1120;
        --surface: #111827;
        --surface-2: #1E293B;
        --line: #334155;
        --line-strong: #475569;
        --ink: #F8FAFC;
        --ink-2: #CBD5E1;
        --ink-3: #94A3B8;
        --accent: #60A5FA;
      }
      html, body, .stApp, [data-testid="stAppViewContainer"], [data-testid="stMain"] {
        background: linear-gradient(180deg, #0B1120 0%, #0F172A 100%) !important;
        background-color: #0B1120 !important;
        color: #F8FAFC !important;
      }
      [data-testid="stHeader"], header[data-testid="stHeader"] {
        background: rgba(11, 17, 32, 0.88) !important;
      }
      [data-testid="stMarkdownContainer"],
      .stApp h1, .stApp h2, .stApp h3, .stApp h4,
      [data-testid="stHeading"] h1, [data-testid="stHeading"] h2, [data-testid="stHeading"] h3,
      [data-testid="stWidgetLabel"] p, [data-testid="stWidgetLabel"] label,
      [data-testid="stTextInput"] label, [data-testid="stSelectbox"] label,
      [data-testid="stSlider"] label {
        color: #F8FAFC !important;
      }
      [data-testid="stCaptionContainer"], .stCaption, [data-testid="stCaptionContainer"] p,
      .app-topbar-meta, .home-meta, .home-card-desc, .offline-toggle-label,
      .ai-read-meta, .ai-read-lbl, .result-disclaimer {
        color: #CBD5E1 !important;
      }
      .app-topbar-title {
        color: #93C5FD !important;
      }
      .app-topbar {
        border-bottom-color: #334155 !important;
      }
      .home-meta-ver {
        background: #1E293B !important;
        color: #93C5FD !important;
        border-color: #334155 !important;
      }
      .home-card-icon-wrap {
        background: #1E293B !important;
        color: #93C5FD !important;
        border-color: #334155 !important;
      }
      .home-card-title {
        color: #F8FAFC !important;
      }
      /* 카드 · 컨테이너 (GLOBAL_CSS_HTML과 동일 이상 명시도) */
      div[data-testid="stVerticalBlock"][class*="st-key-ems-card-"],
      div[data-testid="stVerticalBlockBorderWrapper"][class*="st-key-ems-card-"],
      [class*="st-key-ems-card-"],
      .ai-read-card,
      .briefing-card,
      .empty-guide,
      [data-testid="stVerticalBlockBorderWrapper"] {
        background: linear-gradient(180deg, #162033 0%, #0F172A 100%) !important;
        background-color: #111827 !important;
        border-color: #334155 !important;
        color: #F8FAFC !important;
        box-shadow: 0 4px 16px rgba(0, 0, 0, 0.35) !important;
      }
      .ai-read-val, .briefing-title, .home-card-title, .med-card-title {
        color: #F8FAFC !important;
      }
      .ai-read-row {
        border-bottom-color: #1E293B !important;
      }
      /* 상단 통합 4탭 · 라디오 세그먼트 · 처음으로 버튼 (명시도 완전 매칭) */
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"],
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"],
      .st-key-slim-nav-wrap div[role="radiogroup"] {
        background: linear-gradient(180deg, #1E293B 0%, #111827 100%) !important;
        border: 1px solid #334155 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label,
      .st-key-slim-nav-wrap div[role="radiogroup"] label {
        background: transparent !important;
        color: #CBD5E1 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] label p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] label p,
      .st-key-slim-nav-wrap div[role="radiogroup"] label p {
        color: #CBD5E1 !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked),
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked),
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-selected="true"],
      .st-key-slim-nav-wrap div[role="radiogroup"] label:has(input:checked),
      .st-key-slim-nav-wrap div[role="radiogroup"] label[data-selected="true"] {
        background: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        color: #FFFFFF !important;
      }
      div[data-testid="stHorizontalBlock"]:has(.slim-nav-anchor) div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label:has(input:checked) p,
      div.stRadio div[role="radiogroup"][aria-orientation="horizontal"] > label[data-selected="true"] p,
      .st-key-slim-nav-wrap div[role="radiogroup"] label:has(input:checked) p,
      .st-key-slim-nav-wrap div[role="radiogroup"] label[data-selected="true"] p {
        color: #FFFFFF !important;
      }
      /* 일반 secondary 버튼 · 링크 버튼 · 다중스캔 2열 버튼 · 업로더 버튼 (정확한 명시도 매칭) */
      div.stButton button[kind="secondary"],
      div[data-testid="stButton"] button[kind="secondary"],
      button[data-testid="stBaseButton-secondary"],
      a.stLinkButton,
      [data-testid="stLinkButton"] a,
      [data-testid="stLinkButton"] button,
      .st-key-btn_go_home button,
      .st-key-pill-grid-2col [data-testid="stButton"] button,
      [data-testid="stFileUploaderDropzone"] button {
        background: #1E293B !important;
        background-color: #1E293B !important;
        color: #F8FAFC !important;
        border: 1px solid #475569 !important;
      }
      div.stButton button[kind="secondary"] p,
      div[data-testid="stButton"] button[kind="secondary"] p,
      button[data-testid="stBaseButton-secondary"] p,
      div[data-testid="stButton"] button[kind="secondary"] span,
      button[data-testid="stBaseButton-secondary"] span,
      [data-testid="stLinkButton"] a p,
      .st-key-pill-grid-2col [data-testid="stButton"] button p {
        color: #F8FAFC !important;
      }
      div.stButton button[kind="secondary"]:hover,
      div[data-testid="stButton"] button[kind="secondary"]:hover,
      button[data-testid="stBaseButton-secondary"]:hover,
      .st-key-btn_go_home button:hover,
      .st-key-pill-grid-2col [data-testid="stButton"] button:hover,
      [data-testid="stFileUploaderDropzone"] button:hover {
        background: #334155 !important;
        border-color: #60A5FA !important;
      }
      /* 입력창 · 드롭존 */
      [data-testid="stTextInputRootElement"],
      div[data-baseweb="input"],
      div[data-baseweb="base-input"],
      div[data-baseweb="textarea"],
      div[data-baseweb="select"] > div {
        background: #1E293B !important;
        background-color: #1E293B !important;
        border-color: #475569 !important;
        color: #F8FAFC !important;
      }
      [data-testid="stTextInputField"],
      div[data-baseweb="input"] input,
      div[data-baseweb="textarea"] textarea {
        color: #F8FAFC !important;
        -webkit-text-fill-color: #F8FAFC !important;
      }
      div[data-baseweb="input"] input::placeholder,
      div[data-baseweb="textarea"] textarea::placeholder {
        color: #94A3B8 !important;
        -webkit-text-fill-color: #94A3B8 !important;
      }
      [data-testid="stFileUploaderDropzone"] {
        background: #1E293B !important;
        border-color: #475569 !important;
        color: #F8FAFC !important;
      }
      [data-testid="stFileUploaderDropzone"] small,
      [data-testid="stFileUploaderDropzone"] span {
        color: #CBD5E1 !important;
      }
      /* 알약 칩(st.pills) — 외형 조건 카드 내부 포함 · 입체 그라데이션 질감 */
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button,
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual div[data-baseweb="button-group"] button,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) div[data-baseweb="button-group"] button,
      [data-testid="stButtonGroup"] button[kind="pills"] {
        background: linear-gradient(180deg, #293548 0%, #141D2D 100%) !important;
        color: #E2E8F0 !important;
        border-color: #475569 !important;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.09), 0 2px 4px rgba(0, 0, 0, 0.35) !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button:hover,
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button:hover {
        background: linear-gradient(180deg, #334155 0%, #1E293B 100%) !important;
        border-color: #60A5FA !important;
      }
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[aria-checked="true"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-selected="true"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[kind="pillsActive"],
      div[data-testid="stVerticalBlock"].st-key-ems-card-visual [data-testid="stButtonGroup"] button[data-testid="stBaseButton-pillsActive"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[aria-checked="true"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-selected="true"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[kind="pillsActive"],
      div[data-testid="stVerticalBlockBorderWrapper"]:has(.visual-cond-anchor) [data-testid="stButtonGroup"] button[data-testid="stBaseButton-pillsActive"],
      [data-testid="stButtonGroup"] button[kind="pillsActive"] {
        background: linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%) !important;
        color: #FFFFFF !important;
        border-color: #3B82F6 !important;
        box-shadow: 0 2px 8px rgba(37, 99, 235, 0.45) !important;
      }
      /* 접이식(Expander) & 코드블록 */
      [data-testid="stExpander"] details {
        background: #111827 !important;
        border-color: #334155 !important;
      }
      [data-testid="stExpander"] summary,
      [data-testid="stExpander"] details > summary,
      [data-testid="stExpander"] details[open] > summary,
      [data-testid="stExpander"] summary:focus,
      [data-testid="stExpander"] summary:active {
        background: #1E293B !important;
        color: #93C5FD !important;
      }
      [data-testid="stExpander"] summary p,
      [data-testid="stExpander"] summary span,
      [data-testid="stExpander"] summary svg {
        color: #93C5FD !important;
      }
      [data-testid="stExpander"] summary:hover,
      [data-testid="stExpander"] details[open] > summary:hover {
        background: #334155 !important;
      }
      [data-testid="stExpanderDetails"] {
        background: #111827 !important;
        color: #F8FAFC !important;
      }
      pre, code, [data-testid="stCode"] code {
        background: #1E293B !important;
        color: #F8FAFC !important;
      }
      [data-testid="stCode"], [data-testid="stCode"] pre,
      [data-testid="stCode"] code, [data-testid="stCode"] span {
        color: #F8FAFC !important;
      }
      /* 알림(정보/주의/오류/성공) */
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentInfo"]) {
        background: #172554 !important;
        color: #DBEAFE !important;
        border-color: #1D4ED8 !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentWarning"]) {
        background: #451A03 !important;
        color: #FDE68A !important;
        border-color: #B45309 !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentError"]) {
        background: #450A0A !important;
        color: #FECACA !important;
        border-color: #B91C1C !important;
      }
      [data-testid="stAlertContainer"]:has([data-testid="stAlertContentSuccess"]) {
        background: #052E16 !important;
        color: #BBF7D0 !important;
        border-color: #15803D !important;
      }
      /* 확신도 배지 · 레드플래그 */
      .conf-green { background: #052E16 !important; color: #86EFAC !important; border-color: #166534 !important; }
      .conf-amber { background: #451A03 !important; color: #FDE68A !important; border-color: #92400E !important; }
      .conf-red   { background: #450A0A !important; color: #FCA5A5 !important; border-color: #991B1B !important; }
      .redflag-box {
        background: #450A0A !important;
        border-color: #991B1B !important;
        color: #FECACA !important;
      }
      /* 부록 · 레드플래그 sev-danger / sev-warning / sev-info 카드 다크모드 */
      .sev-danger {
        background: linear-gradient(180deg, #450A0A 0%, #2B0707 100%) !important;
        border: 1px solid #991B1B !important;
        border-left: 6px solid #EF4444 !important;
      }
      .sev-danger .med-card-title { color: #FCA5A5 !important; }
      .sev-danger .med-card-body, .sev-danger .med-card-guide { color: #FECACA !important; }
      .sev-warning {
        background: linear-gradient(180deg, #451A03 0%, #2D1102 100%) !important;
        border: 1px solid #B45309 !important;
        border-left: 6px solid #F59E0B !important;
      }
      .sev-warning .med-card-title { color: #FDE68A !important; }
      .sev-warning .med-card-body, .sev-warning .med-card-guide { color: #FEF3C7 !important; }
      .sev-info {
        background: linear-gradient(180deg, #172554 0%, #0F172A 100%) !important;
        border: 1px solid #1D4ED8 !important;
        border-left: 6px solid #3B82F6 !important;
      }
      .sev-info .med-card-title { color: #93C5FD !important; }
      .sev-info .med-card-body, .sev-info .med-card-guide { color: #DBEAFE !important; }
      details.lite-help > .lite-help-body {
        background: #172554 !important;
        border-color: #1D4ED8 !important;
        color: #DBEAFE !important;
      }
      [data-testid="stTooltipIcon"] svg,
      [data-testid="stTooltipHoverTarget"] svg {
        color: #CBD5E1 !important;
        stroke: #CBD5E1 !important;
      }
      /* 부록 알약 예시 칩 */
      .pill-chip {
        background: #1E293B !important;
        color: #F8FAFC !important;
        border-color: #475569 !important;
      }
    </style>
    """


def render_global_css(dark_mode: bool = False):
    st.markdown(GLOBAL_CSS_HTML, unsafe_allow_html=True)
    if dark_mode:
        st.markdown(DARK_MODE_CSS_HTML, unsafe_allow_html=True)


# 화면 전환 시 최상단 이동(1회성 트리거)
_SCROLL_TOP_SCRIPT = """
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
        """


def render_scroll_top_on_rerun():
    if st.session_state.get("scroll_top_on_next_render"):
        st.session_state["scroll_top_on_next_render"] = False
        components.html(_SCROLL_TOP_SCRIPT, height=0)


# 화면 우측 아래 고정 '맨 위로' 플로팅 버튼 (전체 스크롤 컨테이너 강제 스캔)
_SCROLL_FLOATING_BUTTON_SCRIPT = """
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
    """


def render_floating_scroll_top_button():
    components.html(_SCROLL_FLOATING_BUTTON_SCRIPT, height=0)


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
    _title_style = "font-size: 1.12rem; font-weight: 800; letter-spacing: -0.02em; color: var(--ink, #0F172A); line-height: 1.35; margin: 0;"
    if MD_HELP_SUPPORTED:
        st.markdown(
            f"<div style='{_title_style}'>{title}</div>",
            unsafe_allow_html=True,
            help=help_md,
        )
        return
    esc_help = html.escape(help_md).replace("\n", "<br/>")
    st.markdown(
        "<div style='display: flex; align-items: flex-start; gap: 6px;'>"
        f"<span style='{_title_style}'>{title}</span>"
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
                <span class="med-card-badge">필독</span>
              </div>
              <div class="med-card-body">{r['warning']}</div>
              <div class="med-card-guide">지침 · {r['guideline']}</div>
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

        with st.container(border=True, key=f"ems-card-brief-{prefix}-{sec_idx}"):
            if sec_title:
                st.markdown(f"#### {sec_title}")
            for b_idx, escaped_b, guide_badge, target_rule_id in rendered_bullets:
                if escaped_b:
                    st.markdown(
                        f"<div style='font-size: 14px; line-height: 1.65; margin-bottom: 6px; color: var(--ink, #0F172A);'>• {escaped_b}</div>",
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
        f"<div class='result-disclaimer'>{html.escape(RESULT_DISCLAIMER)}</div>",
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

    - 상단: 'AI 사진 판독 결과' + 확신도 배지(낱알·다중·처방전 동일 위치)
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
        "<div class='ai-read-title'>AI 사진 판독 결과</div>"
        f"<span class='conf-badge ai-read-badge {css}'>{html.escape(conf_text)}</span>"
        "</div>"
        f"{rows_html}{meta_html}"
        "</div>",
        unsafe_allow_html=True,
    )

    if raw_text:
        with st.expander(raw_title, expanded=False):
            st.code(raw_text, language="text")



def build_pill_ai_read_rows(ai: dict, db_total: int, is_strict: bool, auto_note: str = ""):
    """💊 낱알 1정: AI가 읽은 각인·외형·추정 약품 + DB 대조 근거 행을 만든다."""
    front = ai.get("front") or "없음"
    back = ai.get("back") or "없음"
    color2 = ai.get("color2") if ai.get("color2") != ai.get("color") else None
    vis = [x for x in [ai.get("color"), color2, ai.get("shape"), ai.get("form")] if x]
    line_v = ai.get("line")
    line_txt = f" · 분할선 {line_v}" if line_v and line_v != LINE_UNKNOWN else ""
    rows = [
        ("읽은 각인", f"앞 [{front}] · 뒤 [{back}]"),
        ("읽은 외형", (" · ".join(vis) if vis else "미상") + line_txt),
        ("추정 약품", ai.get("drug") or "없음"),
        ("DB 대조", (f"식약처 낱알 DB 정확 일치 후보 {db_total}건" if is_strict else f"식약처 낱알 DB 후보 {db_total}건")),
    ]
    if auto_note:
        rows.append(("오인식 자동 보정", f"🔍 {auto_note} · 1글자 혼동 치환 후 재검색"))
    return rows


def build_pouch_ai_read_rows(pills: list):
    """📦 다중 스캔: AI가 분리한 알약별 각인·외형과 DB 대조 결과 행을 만든다."""
    pills = pills or []
    lines = []
    for idx, p in enumerate(pills, start=1):
        f_txt = p.get("front") or "-"
        b_txt = p.get("back") or "-"
        vis = "/".join([x for x in [p.get("color"), p.get("shape"), p.get("form")] if x]) or "외형 미상"
        line_txt = f"{idx}번 앞[{f_txt}] 뒤[{b_txt}] · {vis}"
        ac = p.get("_auto_correction") or {}
        ac_label = ac.get("label") if isinstance(ac, dict) else ""
        if ac_label:
            line_txt += f" · 🔍 오인식 자동 보정: {ac_label}"
        lines.append(line_txt)
    matched = sum(1 for p in pills if int(p.get("_db_matches", 0) or 0) > 0)
    return [
        ("읽은 알약", f"{len(pills)}개 분리\n" + "\n".join(lines)),
        ("DB 대조", f"식약처 DB 후보 확인 {matched}/{len(pills)}개"),
    ]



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
# v1.4-T 최종: '앱 내 카메라' 라디오 선택을 제거하고 촬영 · 앨범(file_uploader)만 직접 표시한다.
#   (폰 기본 카메라 + 사진첩을 모두 지원하므로 중복 선택·권한 오류를 없앤다. cam_label은 호출 호환용으로 유지)
def render_image_input(upload_label: str, cam_label: str, key_prefix: str):
    # v1.4: 업로더 키 버전은 pill · pouch · rx 모두 각자 보관한다.
    ver_key = f"{key_prefix}_uploader_ver"
    if ver_key not in st.session_state:
        st.session_state[ver_key] = 0
    ver = st.session_state[ver_key]

    widget_key = f"{key_prefix}_up_{ver}"
    st.session_state[f"{key_prefix}_widget_key"] = widget_key
    on_change = _make_upload_on_change(key_prefix, widget_key)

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

    # 남아 있는 다른 위젯(이전 버전) 또는 이미 지운 사진의 보관본은 정리
    if cached:
        st.session_state.pop(cache_key, None)
    st.session_state[f"{key_prefix}_widget_had_file"] = False
    return None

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

    with st.container(border=True, key=f"ems-card-mask-{prefix}"):
        st.markdown("**개인정보 가림 설정 — AI 전송 전 이미지에 직접 적용**")
        if pill_overlap_check:
            if offline:
                st.caption("낱알 1정 모드 기본값은 0%(가림 없음)입니다. 알약 사진에는 환자 성명·주민등록번호가 없어 보통 그대로 두면 되고, 필요할 때만 비율을 올리세요. AI 미사용 모드에서는 이미지를 외부로 전송하지 않습니다.")
            else:
                st.caption("낱알 1정 모드 기본값은 0%(가림 없음)입니다. 알약 사진에는 환자 성명·주민등록번호가 없어 보통 그대로 두면 되고, 필요할 때만 비율을 올리세요. 가림이 알약을 덮으면 아래에 경고가 표시됩니다.")
        elif offline:
            st.caption("상단의 환자 성명·주민등록번호 등이 보이는 부분을 '위에서부터 가릴 비율'로 지정하세요. AI 미사용 모드에서는 이미지를 외부로 전송하지 않습니다. (알약이 가려지면 0%로 낮추세요)")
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
                prev_cap = f"🔒 가림 미리보기 — 상단 {top_pct}% {mask_mode} (AI 미사용 · 전송 안 함)"
            else:
                prev_cap = "가림 미적용 미리보기 (AI 미사용 · 전송 안 함)"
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
                st.info(f"🔒 개인정보 가림 영역: 상단 {top_pct}% ({mask_mode}) — AI 미사용 모드에서는 이미지를 전송하지 않습니다")
            else:
                if pill_overlap_check:
                    st.info("🔓 개인정보 가림 없음(0%) — AI 미사용 모드에서는 이미지를 전송하지 않습니다.")
                else:
                    st.warning("⚠️ 개인정보 가림 영역: 없음 (0%) — AI 미사용 모드에서는 전송하지 않지만, 화면 공유 시 주의하세요.")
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
    _is_dark = bool(st.session_state.get("dark_mode", False))
    _bg = "linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%)" if not _is_dark else "linear-gradient(135deg, #1D4ED8 0%, #3B82F6 100%)"
    components.html(
        f"""
        <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0; font-family: 'Pretendard Variable', Pretendard, -apple-system, BlinkMacSystemFont, 'Malgun Gothic', sans-serif;">
          <input type="hidden" name="search_word" value="{safe_q}" />
          <button type="submit" style="width: 100%; padding: 12px 16px; background: {_bg}; color: #FFFFFF; border: none; border-radius: 10px; font-size: 14px; font-weight: 800; cursor: pointer; box-shadow: 0 3px 10px rgba(30, 58, 138, 0.25);">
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

    _is_dark = bool(st.session_state.get("dark_mode", False))
    _bg = "linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%)" if not _is_dark else "linear-gradient(135deg, #1D4ED8 0%, #3B82F6 100%)"
    forms_html = []
    for drug in drug_list:
        safe_q = html.escape(drug, quote=True)
        forms_html.append(
            f"""
            <form action="https://www.health.kr/searchDrug/search_total_result.asp" method="post" target="_blank" accept-charset="utf-8" style="margin: 0;">
              <input type="hidden" name="search_word" value="{safe_q}" />
              <button type="submit" style="width: 100%; padding: 11px 8px; background: {_bg}; color: #FFFFFF; border: none; border-radius: 10px; font-size: 13.5px; font-weight: 700; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; box-shadow: 0 2px 8px rgba(30, 58, 138, 0.22);">
                💊 {safe_q} 검색
              </button>
            </form>
            """
        )

    rows = (len(drug_list) + 1) // 2
    grid_height = rows * 50 + 8
    components.html(
        f"""
        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px; font-family: 'Pretendard Variable', Pretendard, -apple-system, BlinkMacSystemFont, 'Malgun Gothic', sans-serif;">
          {''.join(forms_html)}
        </div>
        """,
        height=grid_height,
    )

def render_mfds_cards(items: list, key_prefix: str = "mfds"):
    for idx, item in enumerate(items, start=1):
        item_name = item.get("ITEM_NAME") or "-"
        class_name = item.get("CLASS_NAME") or "분류 정보 없음"
        img_url = item.get("ITEM_IMAGE")
        matched_note = item.get("_matched_note", "")
        pf_disp = html.escape(str(item.get("PRINT_FRONT") or "없음"))
        pb_disp = html.escape(str(item.get("PRINT_BACK") or "없음"))

        with st.container(border=True, key=f"ems-card-mfds-{key_prefix}-{idx}"):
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
                    f"<span style='display:inline-block; padding:2px 8px; border-radius:6px; font-size:11.5px; font-weight:600; background:#F1F5F9; color:#475569; border:1px solid #E2E8F0; margin-bottom:2px;'>{html.escape(class_name)}</span>",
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
                    st.caption(matched_note)

                line_info = f"앞({item.get('LINE_FRONT') or '없음'}) / 뒤({item.get('LINE_BACK') or '없음'})"
                c_disp = item.get("COLOR_CLASS1") or "-"
                if item.get("COLOR_CLASS2"):
                    c_disp = f"{c_disp}·{item.get('COLOR_CLASS2')}"
                st.caption(f"외형: {item.get('DRUG_SHAPE') or '-'} · {c_disp} · 분할선 {line_info}")


# ==========================================
# 부록 탭 (서브 탭: 주의 • 경고 / 증상별 현장처치 / 테스트 · 특징 안내)
#   시연 버튼 콜백은 app.py의 apply_sample_* 함수를 인자로 받는다.
# ==========================================
def render_appendix_tab(apply_sample_tylenol, apply_sample_viagra, apply_sample_rx, apply_sample_photo):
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
                            lambda m: f"<mark style='background-color:#FDE68A; color:#0F172A; padding:0 3px; border-radius:3px; font-weight:800;'>{m.group(0)}</mark>",
                            esc,
                        )

                    st.markdown(f"**핵심 주의:** {_hl_txt(r['warning'], app_terms)}", unsafe_allow_html=True)
                    kw_badges = " ".join([
                        (
                            f"<span style='display:inline-block; background-color:#FEF9C3; color:#713F12; "
                            f"border:1px solid #FACC15; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>{html.escape(kw)}</span>"
                        )
                        if (app_terms and any(t in kw.lower() for t in app_terms))
                        else (
                            f"<span style='display:inline-block; background-color:#F1F5F9; color:#334155; "
                            f"border:1px solid #E2E8F0; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:600; margin:3px 4px 2px 0;'>{html.escape(kw)}</span>"
                        )
                        for kw in r["keywords"]
                    ])
                    excl_html = ""
                    if r.get("exclude"):
                        excl_txt = ", ".join(r["exclude"])
                        excl_html = (
                            f"<div style='color:#64748B; font-size:12px; margin-top:6px;'>"
                            f"※ 오탐 방지 제외 품목: {html.escape(excl_txt)}</div>"
                        )

                    st.markdown(f"**근거 지침:** {_hl_txt(r['guideline'], app_terms)}", unsafe_allow_html=True)
                    st.markdown(f"**대표 각인 예시:** {_hl_txt(r.get('sample_imprint', '-'), app_terms)}", unsafe_allow_html=True)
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
                            lambda m: f"<mark style='background-color:#FDE68A; color:#0F172A; padding:0 3px; border-radius:3px; font-weight:800;'>{m.group(0)}</mark>",
                            esc,
                        )

                    for act in t["actions"]:
                        st.markdown(f"• {_hl_tx(act, tx_query)}", unsafe_allow_html=True)
                    st.markdown(f"**지침: {_hl_tx(t['guideline'], tx_query)}**", unsafe_allow_html=True)
                    tags_html = " ".join([
                        (
                            f"<span style='display:inline-block; background-color:#FEF9C3; color:#713F12; "
                            f"border:1px solid #FACC15; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:700; margin:3px 4px 2px 0;'>#{html.escape(tg)}</span>"
                        )
                        if (tx_query and tx_query in tg.lower())
                        else (
                            f"<span style='display:inline-block; background-color:#F1F5F9; color:#334155; "
                            f"border:1px solid #E2E8F0; border-radius:6px; padding:2px 8px; "
                            f"font-size:12px; font-weight:600; margin:3px 4px 2px 0;'>#{html.escape(tg)}</span>"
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

        with st.container(border=True, key="ems-card-appx-bg"):
            st.markdown("#### 💡 개발 배경 및 목적")
            st.markdown(
                "- **현장 문제 해결**: DI(약물중독)·다중 투약 현장에서 흩어진 낱알과 약봉투를 약학정보원에 일일이 검색하느라 발생하는 **초기 처치 시간 지체**를 줄이기 위해 구급대원이 직접 기획·구현\n"
                "- **환각 억제 분업 설계**: 생성형 AI의 단독 추정에 의존하지 않고, **AI(각인·외형 판독) + 식약처 공공 DB(25,551건) + 2023 현장응급처치 표준지침**을 결합한 현장 의사결정 보조 도구\n"
                "- **골든타임 · 안전 확보**: 약물 식별과 동시에 고위험 금기·중독 경고를 연결해, 대원의 판단 속도와 현장 안전을 함께 제고"
            )

        with st.container(border=True, key="ems-card-appx-feat"):
            st.markdown("#### ✨ 핵심 특징 5가지")
            st.markdown(
                "- **① 즉시 검색 · DB 분업**: 이름·사진 모두 내장 **식약처 25,551건 DB**로 **0.06초** 조회\n"
                "- **② 오독 보정 · 2색 캡슐**: 유사문자 보정, 주·보조색 2칸 + 저확신 시 자동 3회 재판독\n"
                "- **③ 2023 표준지침 경고**: 5대 고위험 약물 상단 경고·지침 연결 + 부록 하이라이트\n"
                "- **④ 개인정보 가림 · DB 단독 검색**: 전송 전 상단 픽셀 가림(기본 20%) + 웹 접속 상태에서 AI 없이 식약처 DB만 검색 지원\n"
                "- **⑤ 확신도 배지 · 후보 비교**: 1순위 단정 없이 후보를 나란히 보여 용량 오인 방지"
            )

        with st.container(border=True, key="ems-card-appx-verify"):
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

        with st.container(border=True, key="ems-card-appx-demo"):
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
