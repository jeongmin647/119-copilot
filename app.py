# -*- coding: utf-8 -*-
"""119 약물스캔 v2.0 — 엔트리포인트 · 메인 탭 라우팅(낱알 1정 / 다중 스캔 / 처방전 / 부록).

역할별 모듈(모두 같은 폴더의 평면 .py):
  guidelines_data → pill_db → rx_guard / gemini_client → ui_components → app
"""
import os
import sys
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
# 같은 폴더의 평면 모듈(*.py)을 심볼릭 링크·샌드박스 실행에서도 import할 수 있게 경로를 보강한다.
_MODULE_DIR = os.path.dirname(os.path.realpath(__file__))
for _p in (BASE_DIR, _MODULE_DIR):
    if _p and _p not in sys.path:
        sys.path.insert(0, _p)

import guidelines_data  # noqa: E402
import pill_db  # noqa: E402
import rx_guard  # noqa: E402
import gemini_client  # noqa: E402
import ui_components  # noqa: E402

# 분리된 심볼 re-export (기존 app.py 전역 이름 호환)
from guidelines_data import *  # noqa: E402,F401,F403
from pill_db import *  # noqa: E402,F401,F403
from pill_db import _pill_notes  # noqa: E402,F401
from rx_guard import *  # noqa: E402,F401,F403
from rx_guard import (  # noqa: E402,F401
    _RX_RISK_FREE_RE,
    _is_rx_non_drug_token,
    _rx_has_no_drug_claim,
    _rx_has_unreadable_marker,
)
from gemini_client import *  # noqa: E402,F401,F403
from gemini_client import (  # noqa: E402,F401
    _PRIVACY_PHONE_RE,
    _PRIVACY_RRN_RE,
    _find_privacy_patterns,
)
from ui_components import *  # noqa: E402,F401,F403
from ui_components import (  # noqa: E402,F401
    _image_upload_signature,
    _make_upload_on_change,
    _nav_from_state,
    _store_uploaded_image,
    _supports_markdown_help,
)

# star import가 가져온 모듈 내부 경로 상수(pill_db.BASE_DIR)에 덮이지 않도록 app.py 기준 경로를 다시 고정한다.
BASE_DIR = os.path.dirname(os.path.abspath(__file__))

logger = logging.getLogger("119copilot.timing")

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
# 글로벌 UI / 디자인 커스텀 CSS · 스크롤 처리
# ==========================================
if "dark_mode" not in st.session_state:
    st.session_state["dark_mode"] = False
ui_components.render_global_css(dark_mode=bool(st.session_state.get("dark_mode", False)))
ui_components.render_scroll_top_on_rerun()
ui_components.render_floating_scroll_top_button()

# 1. API 키 불러오기
gemini_client.init_gemini_client()
client = gemini_client.client

# 식약처 낱알 DB 로드 (모듈 폴더가 아닌 app.py 위치 기준 · 배포/샌드박스 동일 동작)
pill_db.init_pill_db(BASE_DIR)
PILL_DB = pill_db.PILL_DB
PILL_DB_BASELINE_DATE = pill_db.PILL_DB_BASELINE_DATE

# 세션 상태 초기화
for key, default in [
    ("current_view", "HOME"),
    ("active_tab", TAB_PILL),
    ("appendix_subtab", APP_SUB_WARNING),
    ("pill_scan_target", MODE_SINGLE_PILL),
    ("pill_uploader_ver", 0),
    ("pouch_uploader_ver", 0),
    ("rx_uploader_ver", 0),
    ("pill_back_uploader_ver", 0),
    ("pouch_back_uploader_ver", 0),
    ("pill_result_page", 1),
    ("pill_offline_mode", False),
    ("last_pill_file_id", ""),
    ("pill_rotate_deg", 0),
    ("pill_back_rotate_deg", 0),
    ("last_pouch_file_id", ""),
    ("pouch_rotate_deg", 0),
    ("pouch_back_rotate_deg", 0),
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
    ("rx_preview_sig", ""),
    ("rx_rotate_deg", 0),
    ("rx_analysis", ""),
    ("rx_drug_list", ""),
    # v1.4-T: 세 탭이 같은 모양으로 쓰는 'AI 사진 판독 결과' 기록 (없으면 None)
    ("pill_ai_read", None),
    ("pouch_ai_read", None),
    ("rx_ai_read", None),
    ("pill_auto_correction", None),
    ("pill_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL),
    ("pill_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("pill_back_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL),
    ("pill_back_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("pouch_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT),
    ("pouch_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("pouch_back_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT),
    ("pouch_back_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("rx_mask_top_pct", PRIVACY_MASK_DEFAULT_PCT),
    ("rx_mask_mode", PRIVACY_MASK_MODE_BLACK),
    ("appendix_focus_rule", ""),
    ("appendix_solo_only", False),
    ("scroll_top_on_next_render", False),
]:
    if key not in st.session_state:
        st.session_state[key] = default


if st.session_state.get("nav_selected") not in NAV_OPTIONS:
    sync_nav_state()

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
    _ac = p_obj.get("_auto_correction")
    st.session_state["pill_auto_correction"] = (
        {
            "from_front": _ac.get("from_front", ""),
            "from_back": _ac.get("from_back", ""),
            "to_front": _ac.get("to_front", ""),
            "to_back": _ac.get("to_back", ""),
            "label": _ac.get("label", ""),
        }
        if isinstance(_ac, dict) and _ac.get("label") else None
    )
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
    st.session_state["pill_back_rotate_deg"] = 0
    st.session_state["last_pouch_file_id"] = ""
    st.session_state["pouch_rotate_deg"] = 0
    st.session_state["pouch_back_rotate_deg"] = 0
    st.session_state["pouch_pills"] = []
    st.session_state["pill_ai_read"] = None
    st.session_state["pouch_ai_read"] = None
    st.session_state["pill_auto_correction"] = None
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
    st.session_state["pill_back_uploader_ver"] = st.session_state.get("pill_back_uploader_ver", 0) + 1
    st.session_state["pouch_back_uploader_ver"] = st.session_state.get("pouch_back_uploader_ver", 0) + 1
    # v1.4: 보관 중인 업로드 사진과 위젯 상태도 함께 비운다.
    for _cache_k in ("pill_img_cache", "pouch_img_cache", "pill_back_img_cache", "pouch_back_img_cache"):
        st.session_state.pop(_cache_k, None)
    st.session_state["pill_widget_had_file"] = False
    st.session_state["pouch_widget_had_file"] = False
    st.session_state["pill_back_widget_had_file"] = False
    st.session_state["pouch_back_widget_had_file"] = False

def show_more_pill_candidates():
    st.session_state["pill_result_page"] = int(st.session_state.get("pill_result_page", 1)) + 1

def apply_imprint_suggestion(orig_front: str, orig_back: str, new_front: str, new_back: str):
    """1탭 유사 각인 보정 칩 — 입력한 유사문자를 실제 DB 각인 제안으로 바꾸고 바로 재검색한다."""
    if orig_front:
        st.session_state["pill_front"] = new_front
    if orig_back:
        st.session_state["pill_back"] = new_back
    st.session_state["pill_auto_correction"] = None
    st.session_state["pill_drug_name"] = ""
    st.session_state["pill_analysis"] = ""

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
    st.session_state["pill_auto_correction"] = None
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
    st.session_state["pill_auto_correction"] = None
    st.session_state.pop("pill_back_img_cache", None)
    st.session_state["pill_back_widget_had_file"] = False
    st.session_state["pill_back_uploader_ver"] = st.session_state.get("pill_back_uploader_ver", 0) + 1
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
# 첫 화면 (HOME): v1.4-T 익숙한 카드 리듬 (A안) + v2.0 1줄 메타 + 즉시 검색
# ==========================================
if st.session_state["current_view"] == "HOME":
    _col_h_title, _col_h_dark = st.columns([3.2, 1.2], vertical_alignment="center")
    with _col_h_title:
        st.title("🚑 119 약물스캔")
    with _col_h_dark:
        if hasattr(st, "toggle"):
            st.toggle("🌙 다크모드", key="dark_mode")
        else:
            st.checkbox("🌙 다크모드", key="dark_mode")
    _home_db_total = len(PILL_DB or [])
    st.markdown(
        f"<div class='home-meta'>식약처 <b>{_home_db_total:,}건</b>"
        "<span class='home-meta-dot'>·</span>2023 표준지침"
        f"<span class='home-meta-dot'>·</span><span class='home-meta-ver'>{html.escape(APP_VERSION)}</span></div>",
        unsafe_allow_html=True,
    )
    st.markdown("#### 🔍 현장에 있는 약물 형태를 선택해 주세요")

    col_pill, col_rx = st.columns(2, gap="medium")

    with col_pill:
        with st.container(border=True, key="ems-card-home-pill"):
            st.markdown(
                """
                <div class="home-card">
                  <div class="home-card-icon-wrap">
                    <svg class="home-card-icon" width="44" height="44" style="width:44px;height:44px;min-width:44px;display:block;" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <rect x="3" y="8.5" width="18" height="7" rx="3.5"></rect>
                      <path d="M12 8.5v7"></path>
                    </svg>
                  </div>
                  <div class="home-card-title">1. 알약만 있어요</div>
                  <div class="home-card-desc">낱알 1정 · 약포지 · 각인/외형으로 고속 조회</div>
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
        with st.container(border=True, key="ems-card-home-rx"):
            st.markdown(
                """
                <div class="home-card">
                  <div class="home-card-icon-wrap">
                    <svg class="home-card-icon" width="44" height="44" style="width:44px;height:44px;min-width:44px;display:block;" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"></path>
                      <path d="M14 3v5h5"></path>
                      <path d="M9 13h6"></path>
                      <path d="M9 17h4"></path>
                    </svg>
                  </div>
                  <div class="home-card-title">2. 처방전이 있어요</div>
                  <div class="home-card-desc">처방전 · 약봉투로 다중 약물 · 경고 일괄 분석</div>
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
        # 모바일 앱과 같은 통합 약품명 매칭(영문 약자↔한글 · 용량 우선 정렬 · 1글자 모음 오독 보정)
        _hq_res = search_drug_name_match(_db_all, home_q, limit=40)
        _hq_similar = bool(_hq_res.get("similar_name"))
        _hq_items = list(_hq_res.get("items") or [])
        _hq_total = int(_hq_res.get("total_count") or 0)
        if not _hq_similar:
            # 기존 분류명(CLASS_NAME) 부분 일치는 약품명 결과 뒤에 합집합으로 유지한다.
            _seen_hq = {id(_it) for _it in _hq_items}
            _hq_class_items = []
            for _it in _db_all:
                _cls_l = str(_it.get("CLASS_NAME") or "").lower()
                if not _cls_l:
                    continue
                for _t in _hq_terms:
                    if _t and _t in _cls_l:
                        if id(_it) not in _seen_hq:
                            _seen_hq.add(id(_it))
                            _hq_class_items.append(_it)
                        break
            _hq_items.extend(_hq_class_items)
            _hq_total += len(_hq_class_items)

        _rf_names = list(_hq_terms) + [str(_it.get("ITEM_NAME") or "") for _it in _hq_items[:5]]
        _rf_fired = render_redflag_alerts(_rf_names, _hq_items[:5], prefix="home_rf")

        if _hq_items:
            _show_limit = 20 if st.session_state.get("home_quick_more", False) else 8
            if _hq_similar:
                render_confidence_badge(
                    "amber",
                    f"⚠️ {RX_PATH_SIMILAR_NAME} — 1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인",
                )
                st.caption(f"📋 식약처 DB 유사 이름 후보: 총 {_hq_total:,}건 중 상위 {min(len(_hq_items), _show_limit)}건 · 정확 일치 아님")
            else:
                st.caption(f"📋 식약처 DB 검색 결과: 총 {_hq_total:,}건 중 상위 {min(len(_hq_items), _show_limit)}건")
            for _idx_h, _it in enumerate(_hq_items[:_show_limit], start=1):
                with st.container(border=True, key=f"ems-card-home-q-{_idx_h}"):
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

    col_single, col_pouch = st.columns(2, gap="medium")

    with col_single:
        with st.container(border=True, key="ems-card-sel-single"):
            st.markdown(
                """
                <div class="home-card">
                  <div class="home-card-icon-wrap">
                    <svg class="home-card-icon" width="44" height="44" style="width:44px;height:44px;min-width:44px;display:block;" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <circle cx="12" cy="12" r="8.5"></circle>
                      <path d="M12 3.5v17"></path>
                    </svg>
                  </div>
                  <div class="home-card-title">낱알 1정 식별 <span class="tag-ok">권장</span></div>
                  <div class="home-card-desc">알약 1정 근접 촬영 또는 식별문자(앞·뒤) 직접 입력 — <b>가장 정확함</b></div>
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
        with st.container(border=True, key="ems-card-sel-pouch"):
            st.markdown(
                """
                <div class="home-card">
                  <div class="home-card-icon-wrap">
                    <svg class="home-card-icon" width="44" height="44" style="width:44px;height:44px;min-width:44px;display:block;" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <rect x="4" y="4" width="7" height="7" rx="1.5"></rect>
                      <rect x="13" y="4" width="7" height="7" rx="1.5"></rect>
                      <rect x="4" y="13" width="7" height="7" rx="1.5"></rect>
                      <rect x="13" y="13" width="7" height="7" rx="1.5"></rect>
                    </svg>
                  </div>
                  <div class="home-card-title">약포지 · 여러 알 <span class="tag-warn">비권장</span></div>
                  <div class="home-card-desc">약포지나 흩어진 여러 알약을 한 번에 찍어 다중 검색 · 비닐 빛 반사·뒤집힘으로 인식률은 낮음 (보조용)</div>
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

# 초슬림 1줄 타이틀 바 + 다크모드 스위치
_col_tb_title, _col_tb_dark = st.columns([3.4, 1.1], vertical_alignment="center")
with _col_tb_title:
    st.markdown(
        """
        <div class="app-topbar">
          <span class="app-topbar-title">🚑 119 약물스캔</span>
          <span class="app-topbar-meta">식약처 DB · 2023 표준지침</span>
        </div>
        """,
        unsafe_allow_html=True,
    )
with _col_tb_dark:
    if hasattr(st, "toggle"):
        st.toggle("🌙 다크", key="dark_mode")
    else:
        st.checkbox("🌙 다크", key="dark_mode")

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
        "켜면 Gemini AI 호출 없이 입력한 각인·외형 조건과 약품명으로 식약처 낱알 DB만 검색합니다. "
        "웹 화면 접속(인터넷 연결)은 필요하며, 레드플래그 경고와 부록 연결은 로컬 규칙으로 그대로 동작합니다."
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
                "<span class='offline-toggle-label'>🔌 AI 없이 DB만으로 찾기 (웹 접속 상태 · AI 미사용)</span>",
                unsafe_allow_html=True,
                help=_offline_help,
            )
        else:
            st.markdown(
                "<div style='display:flex; align-items:center; gap:6px;'>"
                "<span class='offline-toggle-label'>🔌 AI 없이 DB만으로 찾기 (웹 접속 상태 · AI 미사용)</span>"
                f"<details class='lite-help'><summary>?</summary><div class='lite-help-body'>{html.escape(_offline_help)}</div></details>"
                "</div>",
                unsafe_allow_html=True,
            )
    offline_mode = bool(offline_mode)
    if offline_mode:
        st.info("🔌 AI 호출 없음 · 식약처 DB만 사용 중 (웹 접속 상태 필요) — 사진 자동 판독과 AI 브리핑이 꺼지고, 각인·외형·약 이름 직접 검색만 동작합니다.")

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
        # v2.21: 낱알 1정 탭에도 선택적 뒷면 사진 업로더 — 2장을 함께 올리면 앞·뒤 동시 판독
        with st.expander(
            "➕ 뒷면 사진 추가 (선택) — 알약을 뒤집어 뒷면 각인까지 함께 판독",
            expanded=bool(st.session_state.get("pill_back_img_cache") or st.session_state.get("pill_back_widget_had_file")),
        ):
            pill_back_file = render_image_input(
                "➕ 뒷면 사진 추가 (선택)",
                "뒤집은 알약 뒷면을 촬영하세요",
                "pill_back",
            )
            if pill_back_file is not None:
                st.caption("📸 앞면 + 뒷면 2장이 모두 있으면 두 장을 함께 판독합니다.")
        if pill_file is not None and pill_back_file is not None:
            st.info("📸 앞면 + 뒷면 2장으로 정확도를 높여 판독합니다.")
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

            # v2.21: 뒷면 사진이 있으면 같은 방식으로 전처리·개인정보 가림 후 2장을 함께 판독한다.
            pill_back_masked = None
            pill_back_privacy_safe = True
            pill_back_id_part = ""
            if pill_back_file is not None:
                try:
                    pill_back_deg = st.session_state.get("pill_back_rotate_deg", 0)
                    pb_orig, pb_proc = prepare_image(pill_back_file, pill_back_deg)
                except Exception:
                    st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
                    st.stop()
                pill_back_masked, pill_back_privacy_safe, pill_back_mask_pct, pill_back_mask_mode = render_privacy_mask_controls(
                    "pill_back", pb_proc, "last_pill_file_id",
                    default_pct=PRIVACY_MASK_DEFAULT_PCT_SINGLE_PILL, offline=offline_mode, pill_overlap_check=True
                )
                if pill_back_deg:
                    st.caption(f"↻ 뒷면 사진 회전 {pill_back_deg}° 적용됨")
                pill_back_id_part = f"_b{getattr(pill_back_file, 'file_id', pill_back_file.name)}_{pill_back_file.size}_{pill_back_deg}"

            cur_pill_id = f"{getattr(pill_file, 'file_id', pill_file.name)}_{pill_file.size}_{cur_deg}{pill_back_id_part}"
            if cur_pill_id != st.session_state.get("pill_flow_file_id"):
                st.session_state["pill_flow_file_id"] = cur_pill_id
                st.session_state["pill_flow_started_at"] = time.perf_counter()
            st.session_state["pill_timing_prep_ms"] = round(_prep_ms, 2)
            if offline_mode:
                st.info("🔌 AI 미사용 모드 — 사진 자동 판독(AI)을 실행하지 않습니다. 아래 2번 칸에 각인·외형을 직접 입력해 검색하세요.")
            elif not pill_privacy_safe:
                st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif pill_back_file is not None and not pill_back_privacy_safe:
                st.warning("🔒 뒷면 사진에서 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif cur_pill_id != st.session_state["last_pill_file_id"]:
                has_back_photo = pill_back_file is not None
                pill_prompt = build_pill_prompt(with_back=has_back_photo)
                _pill_contents = [pill_prompt, p_masked] + ([pill_back_masked] if has_back_photo else [])
                with st.status("⚡ AI 알약 판독 진행 중...", expanded=True) as status:
                    try:
                        mask_note = f"상단 {pill_mask_pct}% {pill_mask_mode}" if pill_mask_pct > 0 else "가림 없음(0%)"
                        st.write(f"① 이미지 선명도 · 대비 보정 · 개인정보 가림 적용 완료 ({mask_note})")
                        st.write("② 각인 문자 · 분할선 · 외형 AI 판독 중..." + (" (앞면 + 뒷면 2장)" if has_back_photo else ""))
                        _t_ai0 = time.perf_counter()
                        p_res = call_gemini_safe(
                            _pill_contents,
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
                                    _pill_contents,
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
                            "two_photo": bool(has_back_photo),
                        }
                        st.session_state["pill_analysis"] = brief
                        st.session_state["auto_fill_kpic_from_mfds"] = True

                        status.update(label="✅ 알약 판독 및 DB 대조 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 알약 자동 판독 오류", state="error", expanded=True)
                        logger.warning("[AI_ERROR] pill_read %s", mask_secrets(e, 200))
                        st.error(f"알약 자동 판독 오류: {describe_ai_error(e)}")

            render_rotation_controls("pill_rotate_deg", "last_pill_file_id", "pill")
            if pill_back_file is not None:
                render_rotation_controls("pill_back_rotate_deg", "last_pill_file_id", "pill_back")

    else:
        render_section_help(
            "1. 📦 다중 스캔 — 약포지 · 여러 알 한 번에 (비권장)",
            "**⚠️ 다중 스캔 촬영 팁**\n"
            "- 알약끼리 겹치지 않게 떨어뜨려 놓고 각인이 보이는 면이 위로 오게 촬영하세요.\n"
            "- 약포지 비닐은 펴서 빛 반사가 적은 각도를 찾아 촬영하세요.",
        )
        st.warning("⚠️ **비권장 기능:** 약포지나 바닥에 흩어진 여러 알약을 한 번에 찍어 다중 검색하는 기능입니다. 비닐 빛 반사·겹침·뒤집힌 알약 때문에 인식률이 낮습니다. 가급적 **낱알 1정 촬영** 또는 아래 **식별문자 직접 입력**을 이용해 주세요.")
        pouch_file = render_image_input(
            "📸 약포지 · 여러 알 앞면 촬영 또는 앨범 선택",
            "여러 알약이 한 화면에 다 들어오게 담아 촬영하세요",
            "pouch",
        )
        # v2.21: 다중 스캔 앞면/뒷면 2개 업로더 — 1장만 올려도 동작, 2장 모두 올리면 좌우 대칭 매칭 2장 동시 판독
        with st.expander(
            "➕ 뒷면 사진 추가 (선택) — 약포지를 좌우로 뒤집어 뒷면까지 함께 판독",
            expanded=bool(st.session_state.get("pouch_back_img_cache") or st.session_state.get("pouch_back_widget_had_file")),
        ):
            pouch_back_file = render_image_input(
                "➕ 뒷면 사진 추가 (선택 · 약포지를 좌우로 뒤집어 촬영)",
                "약포지를 뒤집어 뒷면을 촬영하세요",
                "pouch_back",
            )
            if pouch_back_file is not None:
                st.caption("📸 앞면 + 뒷면 2장이 모두 있으면 약포지를 좌우로 뒤집은 대칭 위치·모양·색상으로 알약을 짝지어 판독합니다.")
        if pouch_file is not None and pouch_back_file is not None:
            st.info("📸 앞면 + 뒷면 2장으로 정확도를 높여 판독합니다.")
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

            # v2.21: 뒷면 사진이 있으면 같은 방식으로 전처리·개인정보 가림 후 2장을 함께 판독한다.
            pouch_back_masked = None
            pouch_back_privacy_safe = True
            pouch_back_id_part = ""
            if pouch_back_file is not None:
                try:
                    cur_pb_deg = st.session_state.get("pouch_back_rotate_deg", 0)
                    pbo_orig, pbo_proc = prepare_image(pouch_back_file, cur_pb_deg)
                except Exception:
                    st.error("이미지 파일(JPG/PNG)만 업로드해 주세요.")
                    st.stop()
                pouch_back_masked, pouch_back_privacy_safe, pouch_back_mask_pct, pouch_back_mask_mode = render_privacy_mask_controls(
                    "pouch_back", pbo_proc, "last_pouch_file_id", default_pct=PRIVACY_MASK_DEFAULT_PCT, offline=offline_mode
                )
                if cur_pb_deg:
                    st.caption(f"↻ 뒷면 사진 회전 {cur_pb_deg}° 적용됨")
                pouch_back_id_part = f"_b{getattr(pouch_back_file, 'file_id', pouch_back_file.name)}_{pouch_back_file.size}_{cur_pb_deg}"

            cur_pouch_id = f"{getattr(pouch_file, 'file_id', pouch_file.name)}_{pouch_file.size}_{cur_p_deg}{pouch_back_id_part}"
            if offline_mode:
                st.info("🔌 AI 미사용 모드 — 약포지·여러 알 자동 분리(AI)를 실행하지 않습니다. 낱알 1정 모드에서 각인·외형을 직접 입력하거나 아래 약 이름 검색을 이용하세요.")
            elif not pouch_privacy_safe:
                st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif pouch_back_file is not None and not pouch_back_privacy_safe:
                st.warning("🔒 뒷면 사진에서 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
            elif cur_pouch_id != st.session_state["last_pouch_file_id"]:
                has_pouch_back = pouch_back_file is not None
                pouch_prompt = build_pouch_prompt(with_back=has_pouch_back)
                _pouch_contents = [pouch_prompt, po_masked] + ([pouch_back_masked] if has_pouch_back else [])
                with st.status("⚡ 약포지 · 여러 알 분리 분석 중...", expanded=True) as status:
                    try:
                        st.write(f"① 약포지·여러 알 이미지 선명도 보정 · 개인정보 가림 적용 완료 (상단 {pouch_mask_pct}% {pouch_mask_mode})")
                        st.write("② 개별 알약 위치 · 외형 · 각인 분리 중..." + (" (앞면 + 뒷면 2장)" if has_pouch_back else ""))
                        _t_po0 = time.perf_counter()
                        po_res = call_gemini_safe(
                            _pouch_contents,
                            {
                                "temperature": 0.1,
                                "max_output_tokens": 1200,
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
                            _c_items, _c_strict, _c_total = search_local_pill_db(
                                _c_fc, _c_bc, c_pill["color"], c_pill["shape"], c_pill["form"], _c_el,
                                return_total=True, allow_similar=False,
                            )
                            if int(_c_total or 0) == 0:
                                # v2.21 — AI 오인식 자동 보정: 0건 + 각인 2글자 이상이면 1글자 혼동 치환 후보로 재검색
                                _ac = find_auto_corrected_imprint_match(
                                    _c_fc, _c_bc, c_pill["color"], c_pill["shape"], c_pill["form"], _c_el,
                                )
                                if _ac:
                                    c_pill["_auto_correction"] = {
                                        "from_front": _ac["from_front"], "from_back": _ac["from_back"],
                                        "to_front": _ac["to_front"], "to_back": _ac["to_back"],
                                        "label": _ac["label"],
                                    }
                                    c_pill["_db_matches"] = int(_ac["total_count"])
                                    continue
                                # 자동 보정도 실패하면 기존처럼 유사문자 보정(rank 3) 결과라도 보여 준다.
                                _c_items, _c_strict, _c_total = search_local_pill_db(
                                    _c_fc, _c_bc, c_pill["color"], c_pill["shape"], c_pill["form"], _c_el,
                                    return_total=True, allow_similar=True,
                                )
                            c_pill["_db_matches"] = int(_c_total)

                        st.session_state["last_pouch_file_id"] = cur_pouch_id
                        st.session_state["pouch_pills"] = clean_pills
                        st.session_state["pouch_ai_read"] = {
                            "pills": [dict(p) for p in clean_pills],
                            "ai_ms": _po_ms,
                            "raw": mask_sensitive_info(po_res.text or ""),
                            "two_photo": bool(has_pouch_back),
                        }
                        status.update(label=f"✅ 총 {len(clean_pills)}개 알약 분리 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 약포지 · 여러 알 분리 분석 오류", state="error", expanded=True)
                        logger.warning("[AI_ERROR] pouch_read %s", mask_secrets(e, 200))
                        st.error(f"약포지 · 여러 알 분리 분석 오류: {describe_ai_error(e)}")

            render_rotation_controls("pouch_rotate_deg", "last_pouch_file_id", "pouch")
            if pouch_back_file is not None:
                render_rotation_controls("pouch_back_rotate_deg", "last_pouch_file_id", "pouch_back")

        if st.session_state["pouch_pills"]:
            # v1.4-T: 💊 낱알 1정 · 📄 처방전과 같은 모양의 'AI 사진 판독 결과' 카드
            _pouch_conf_lv, _pouch_conf_tx = calc_pouch_confidence(st.session_state["pouch_pills"])
            _pouch_ai_r = st.session_state.get("pouch_ai_read") or {}
            _pouch_meta = []
            if _pouch_ai_r.get("two_photo"):
                _pouch_meta.append("📸 앞+뒤 2장 판독")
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

        # 다중 스캔 — 약품명 빠른 검색/대조 (모바일 앱과 같은 규칙: 영문 약자↔한글 · 용량 우선 정렬 · 1글자 모음 오독 보정)
        with st.expander(
            "🔎 다중 스캔 — 약품명 빠른 검색/대조 (사진 없이 바로 조회)",
            expanded=bool(st.session_state.get("pouch_quick_name_query")),
        ):
            _pq_query = st.text_input(
                "약품명 일부 입력 (예: 타이레놀, PMS, 피마솔로정 30mg)",
                key="pouch_quick_name_query",
                placeholder="예: 피마솔로정 30mg",
            ).strip()
            if _pq_query:
                _pq_res = search_drug_name_match(PILL_DB, _pq_query, limit=20)
                _pq_items = list(_pq_res.get("items") or [])
                _pq_total = int(_pq_res.get("total_count") or 0)
                _pq_similar = bool(_pq_res.get("similar_name"))
                if _pq_items:
                    if _pq_similar:
                        render_confidence_badge(
                            "amber",
                            f"⚠️ {RX_PATH_SIMILAR_NAME} — 1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인",
                        )
                        st.caption(f"🔎 '{_pq_query}' 유사 이름 후보 **{_pq_total}건** · 확인 필요 · 상위 {len(_pq_items)}건 표시")
                    else:
                        st.caption(f"🔎 '{_pq_query}' 이름 일치 **{_pq_total}건** · 상위 {len(_pq_items)}건 표시")
                    render_mfds_cards(_pq_items, key_prefix="pouch-quick")
                else:
                    st.warning(f"식약처 낱알 DB에서 '{_pq_query}' 이름이 일치하는 항목을 찾지 못했습니다.")

    render_section_help(
        "2. 식별문자(앞·뒤) 입력 · 조회",
        "**💡 분할선 · 두 줄 각인 입력 예시**\n"
        "- 음각 분할선(-, +)은 글자가 아닙니다.\n"
        "- 위 `DW` / 아래 `LXN` → `DWLXN`으로 붙여서 입력",
    )
    st.caption("※ 유사 문자(`0↔O`, `1↔I↔L`, `5↔S`, `8↔B`, `2↔Z`, `H↔N↔M`, `E↔F`, `C↔G`, `U↔V`, `P↔R`) 자동 보정 · 각인 없는 무지 연질캡슐은 색·모양·제형만 입력해도 후보가 나옵니다")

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
    with st.container(border=True, key="ems-card-visual"):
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

    # 뒷면 미입력과 '각인 없음 확인'을 구별한다(예: 뒷면에 '없음'을 직접 입력한 경우).
    back_marked_none = str(back_raw or "").strip() in {"없음", "무", "민무늬", "각인없음"}

    cur_pill_sig = (front_clean, back_clean, sel_color, sel_color2, sel_shape, sel_form, effective_line)
    if st.session_state["prev_pill_sig"] is not None and st.session_state["prev_pill_sig"] != cur_pill_sig:
        st.session_state["pill_drug_name"] = ""
        st.session_state["pill_analysis"] = ""
        st.session_state["pill_result_page"] = 1
        # 사진 판독 후 사용자가 각인·외형을 바꾸면, 원본 AI 판독 카드는 지금 값이 아니므로
        # 화면에서 숨긴다(기록은 남겨 두고, 값을 원래대로 돌리면 카드가 다시 보인다).
    st.session_state["prev_pill_sig"] = cur_pill_sig

    has_any_input = any([front_clean, back_clean, sel_color, sel_color2, sel_shape, sel_form, line_for_cond])
    _pill_ai_r = st.session_state.get("pill_ai_read")
    _is_ai_sig = bool(_pill_ai_r and _pill_ai_r.get("sig") == cur_pill_sig)
    _prev_corr = st.session_state.get("pill_auto_correction")
    if _prev_corr and not (
        isinstance(_prev_corr, dict)
        and _prev_corr.get("from_front") == clean_imprint_key(front_clean)
        and _prev_corr.get("from_back") == clean_imprint_key(back_clean)
    ):
        st.session_state["pill_auto_correction"] = None
        _prev_corr = None
    _try_auto_correct = _is_ai_sig or bool(
        isinstance(_prev_corr, dict)
        and _prev_corr.get("from_front") == clean_imprint_key(front_clean)
        and _prev_corr.get("from_back") == clean_imprint_key(back_clean)
    )
    pill_auto_correction = None
    pill_suggestions = []
    if has_any_input:
        # AI 추정 약품명(pill_drug_name) 일치 항목을 정렬 최우선으로 부스트 + 전체 건수 반환
        _t_db0 = time.perf_counter()
        _name_hint = st.session_state.get("pill_drug_name", "")
        if _try_auto_correct:
            # v2.21 — AI 판독 결과: 먼저 정확/부분 매칭만 시도 (유사문자 자동 fallback 제외)
            pill_items, is_strict_match, pill_total_count = search_local_pill_db(
                front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
                name_hint=_name_hint, return_total=True, color2_val=sel_color2, allow_similar=False,
            )
            if int(pill_total_count or 0) == 0:
                # v2.21 — 0건 + 각인 2글자 이상이면 혼동 그룹 1글자 치환 후보로 자동 재검색
                _ac = find_auto_corrected_imprint_match(
                    front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
                    color2=sel_color2, name_hint=_name_hint,
                )
                if _ac:
                    pill_items = _ac["items"]
                    is_strict_match = _ac["is_strict_match"]
                    pill_total_count = _ac["total_count"]
                    pill_auto_correction = {
                        "from_front": _ac["from_front"], "from_back": _ac["from_back"],
                        "to_front": _ac["to_front"], "to_back": _ac["to_back"],
                        "label": _ac["label"],
                    }
                    st.session_state["pill_auto_correction"] = pill_auto_correction
                else:
                    st.session_state["pill_auto_correction"] = None
                    # 자동 보정도 실패하면 기존처럼 유사문자 보정(rank 3) 결과라도 보여 준다.
                    pill_items, is_strict_match, pill_total_count = search_local_pill_db(
                        front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
                        name_hint=_name_hint, return_total=True, color2_val=sel_color2, allow_similar=True,
                    )
        else:
            pill_items, is_strict_match, pill_total_count = search_local_pill_db(
                front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
                name_hint=_name_hint, return_total=True, color2_val=sel_color2,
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
        # 1탭 유사 각인 보정 제안 — 정확 일치가 없거나(0건) 유사문자 보정에만 의존한 결과일 때
        if pill_auto_correction is None:
            _has_exact_item = any("유사문자 보정" not in str(it.get("_matched_note", "")) for it in pill_items)
            if int(pill_total_count or 0) == 0 or not _has_exact_item:
                pill_suggestions = suggest_confusable_imprints(
                    front_clean, back_clean, sel_color, sel_shape, sel_form, effective_line,
                    color2=sel_color2, limit=3,
                )
        else:
            # 자동 보정 결과도 입력칸에 바로 적용할 수 있는 보정 칩으로 함께 보여 준다.
            _cf = pill_auto_correction["to_front"]
            _cb = pill_auto_correction["to_back"]
            pill_suggestions = [{
                "front": _cf, "back": _cb,
                "label": (f"{_cf} / {_cb}" if (_cf and _cb) else (_cf or _cb)),
                "total": int(pill_total_count or 0),
                "is_strict": bool(is_strict_match),
            }]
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
        # v2.21 — 자동 보정으로 찾은 경우 확신도·대조 조건 요약은 보정된 각인 기준으로 계산한다.
        _eff_front = pill_auto_correction["to_front"] if pill_auto_correction else front_clean
        _eff_back = pill_auto_correction["to_back"] if pill_auto_correction else back_clean
        if pill_auto_correction:
            st.info(
                f"🔍 오인식 자동 보정: {pill_auto_correction['label']} — "
                "AI가 잘못 읽은 각인 1글자를 혼동 문자(H↔N↔M 등)로 바꿔 재검색한 결과입니다. 원본 각인·외형을 확인하세요."
            )
        # 결과 최상단: AI 판독 카드(사진 판독 직후) 또는 식약처 DB 매칭 3단계 확신도 배지
        conf_level, conf_text = calc_pill_confidence(
            pill_items, pill_total_count, _eff_front, _eff_back,
            color=sel_color, shape=sel_shape, form=sel_form, line=effective_line,
            color2=sel_color2, is_strict_match=is_strict_match, back_marked_none=back_marked_none,
            auto_corrected=bool(pill_auto_correction),
        )
        _pill_ai_r = st.session_state.get("pill_ai_read")
        # 카드에는 낱알 1정 사진 판독값이 들어가므로, 낱알 1정 모드에서 그 값이 그대로일 때만 보인다.
        # (다중 스캔은 자체 카드를 쓰고, 여기서는 기존처럼 확신도 배지만 보인다)
        if _pill_ai_r and is_single_mode and _pill_ai_r.get("sig") == cur_pill_sig:
            _ai_meta = []
            if _pill_ai_r.get("two_photo"):
                _ai_meta.append("📸 앞+뒤 2장 판독")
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
                build_pill_ai_read_rows(
                    _pill_ai_r, pill_total_display, is_strict_match,
                    auto_note=(pill_auto_correction["label"] if pill_auto_correction else ""),
                ),
                meta=" · ".join(_ai_meta),
                raw_text=_pill_ai_r.get("raw") or "",
                raw_title="📄 AI 1차 판독 원문 보기",
            )
        else:
            render_result_badge_row(conf_level, conf_text)
        # v1.4-T-1220: 대조한 조건 / 비어 있는 조건 / 유사문자 보정 여부를 1줄 캡션으로 표시 (카드 레이아웃 유지)
        st.caption(
            build_pill_condition_summary(
                _eff_front, _eff_back,
                color=sel_color, shape=sel_shape, form=sel_form, line=effective_line,
                color2=sel_color2, items=pill_items, back_marked_none=back_marked_none,
            )
        )
        # 1탭 유사 각인 보정 칩 — 결과 바로 아래에서 누르면 입력을 바꾸고 즉시 재검색
        if pill_suggestions:
            with st.container(border=True, key="imprint-suggestion-box"):
                st.caption("💡 혹시 이 각인인가요? 눌러서 바로 다시 검색")
                for _sugg_i, _sugg in enumerate(pill_suggestions):
                    _sugg_key = hashlib.md5(f"{_sugg['front']}|{_sugg['back']}|{_sugg_i}".encode("utf-8")).hexdigest()[:10]
                    st.button(
                        f"🔍 유사 각인 보정: {_sugg['label']} ({_sugg['total']}건)",
                        key=f"pill_sugg_{_sugg_key}",
                        on_click=apply_imprint_suggestion,
                        args=(front_clean, back_clean, _sugg["front"], _sugg["back"]),
                        use_container_width=True,
                    )

    pill_rf_ids = render_redflag_alerts([st.session_state.get("pill_drug_name", "")], pill_items, is_single_pill_tab=True, prefix="pill_rf") or set()

    if run_criteria_ai:
        if has_any_input:
            cond_list = []
            if _eff_front:
                cond_list.append(f"앞면각인:{_eff_front}")
            if _eff_back:
                cond_list.append(f"뒷면각인:{_eff_back}")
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

            criteria_prompt = build_criteria_prompt(cond_list, db_context_str)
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
                    logger.warning("[AI_ERROR] pill_criteria %s", mask_secrets(e, 200))
                    st.error(f"후보 약품 판별 오류: {describe_ai_error(e)}")
        else:
            st.warning("앞·뒤 각인이나 모양·색상·제형·분할선 중 하나 이상을 먼저 입력/선택해 주세요.")

    if (not offline_mode) and st.session_state["pill_analysis"]:
        st.subheader("🩺 AI 현장 브리핑")
        st.caption("AI가 입력 조건과 식약처 DB 후보를 바탕으로 요약한 참고 브리핑입니다. 같은 규칙은 위 현장 필독 경고에서 이미 표시되어 중복 생략됩니다.")
        render_structured_briefing(st.session_state["pill_analysis"], prefix="pill", skip_rule_ids=pill_rf_ids)

    if offline_mode:
        st.markdown("**🔎 약 이름으로 직접 찾기 (AI 없이 DB 검색 · 웹 접속 상태)**")
        st.caption("AI 호출 없이 식약처 낱알 DB에서 약품명이 부분 일치하는 항목을 최대 4건 찾습니다.")
        offline_name_query = st.text_input(
            "약품명 일부 입력 (예: 타이레놀, 플라빅스, 노바스크)",
            key="pill_offline_name_query",
            placeholder="예: 플라빅스",
        ).strip()
        if offline_name_query:
            offline_name_res = search_drug_name_match(PILL_DB, offline_name_query, limit=4)
            offline_name_items = list(offline_name_res.get("items") or [])
            offline_name_total = int(offline_name_res.get("total_count") or 0)
            offline_name_similar = bool(offline_name_res.get("similar_name"))
            if offline_name_items:
                if offline_name_similar:
                    render_confidence_badge(
                        "amber",
                        f"⚠️ {RX_PATH_SIMILAR_NAME} — 1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인",
                    )
                    st.caption(f"🔎 '{offline_name_query}' 유사 이름 후보 **{offline_name_total}건** · 확인 필요 (최대 4건 표시)")
                else:
                    st.caption(f"🔎 '{offline_name_query}' 이름 일치 **{offline_name_total}건** (최대 4건 표시)")
                render_mfds_cards(offline_name_items, key_prefix="offline")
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

            render_mfds_cards(pill_items[:shown_n], key_prefix="pill")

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
    st.caption("ℹ️ 처방전 스캔은 AI 호출이 필요합니다. AI를 쓸 수 없는 환경에서는 **💊 낱알 탭**의 '🔌 AI 없이 DB만으로 찾기(웹 접속 상태 · AI 미사용)'를 이용해 주세요.")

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
        st.session_state["rx_preview_sig"] = ""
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
        cur_rx_sig = f"{cur_rx_id}|{rx_mask_pct}|{rx_mask_mode}"

        # v1.4-T-1220: 새 사진이거나 가림 비율·방식이 바뀌면 이전 분석 결과·승인 상태를 초기화한다.
        if cur_rx_sig != st.session_state.get("rx_preview_sig", ""):
            st.session_state["rx_analysis"] = ""
            st.session_state["rx_ai_read"] = None
            st.session_state["rx_drug_list"] = ""
            st.session_state["last_rx_file_id"] = ""
            st.session_state["rx_preview_sig"] = cur_rx_sig
        elif (
            st.session_state.get("last_rx_file_id", "") == ""
            and st.session_state.get("rx_ai_read") is not None
        ):
            # '이 가림 설정으로 다시 판독하기' 등으로 승인만 해제된 경우
            st.session_state["rx_analysis"] = ""
            st.session_state["rx_ai_read"] = None
            st.session_state["rx_drug_list"] = ""

        if not rx_privacy_safe:
            st.warning("🔒 가림 후에도 개인정보 패턴이 감지되어 AI 전송을 보류했습니다. 위 가림 비율을 늘리거나 가림 방식을 바꾼 뒤 다시 시도해 주세요.")
        else:
            _rx_is_done = (st.session_state.get("last_rx_file_id", "") == cur_rx_sig)
            if _rx_is_done:
                st.caption("✅ 이 사진·가림 설정으로 분석을 완료했습니다. 사진이나 가림 비율·방식을 바꾸면 이전 결과가 초기화되고 다시 확인 후 분석합니다.")
            else:
                st.caption("🔒 위 가림 미리보기를 확인한 뒤 [🔍 가림 확인 후 분석 시작] 버튼을 눌러야 AI로 전송·분석이 시작됩니다.")
            _rx_start = st.button(
                "🔍 가림 확인 후 분석 시작",
                key="rx_start_analysis_btn",
                type="primary",
                use_container_width=True,
                disabled=_rx_is_done,
            )
            if _rx_start and not _rx_is_done:
                rx_prompt = build_rx_prompt()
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

                        raw_list_line = ""
                        if "[추출약품목록]" in full_text:
                            part = full_text.split("[추출약품목록]")[1].split("[")[0].strip()
                            if part:
                                raw_list_line = next((ln.strip().lstrip("- ").strip() for ln in part.splitlines() if ln.strip()), "")

                        # v1.4-T-1220: 판독 불가/일부 판독은 프롬프트가 아니라 코드 단에서 강제 판정·차단한다.
                        parsed_drugs = parse_rx_drug_line(raw_list_line)
                        rx_status = classify_rx_reading(parsed_drugs, full_text, raw_list_line)
                        rx_state = rx_status.get("state", "ok")
                        if rx_state == "ok":
                            guarded_brief = display_brief
                            safe_raw = full_text
                        elif rx_state == "partial":
                            guarded_brief = build_rx_guarded_summary(rx_status) + "\n\n" + sanitize_rx_unsafe_claims(display_brief, "partial")
                            safe_raw = sanitize_rx_unsafe_claims(full_text, "partial")
                        else:
                            guarded_brief = build_rx_guarded_summary(rx_status)
                            safe_raw = sanitize_rx_unsafe_claims(full_text, "unreadable")

                        st.session_state["rx_analysis"] = guarded_brief
                        st.session_state["last_rx_file_id"] = cur_rx_sig
                        st.session_state["rx_drug_list"] = ", ".join(parsed_drugs)

                        # v1.4-T: AI가 읽은 처방전 내용을 'AI 사진 판독 결과' 카드용으로 보관한다.
                        st.session_state["rx_ai_read"] = {
                            "drugs": list(parsed_drugs),
                            "drug_list_str": st.session_state["rx_drug_list"],
                            "ai_ms": _rx_ms,
                            "raw": safe_raw,
                            "status": rx_status,
                        }

                        status.update(label="✅ 처방전 분석 완료!", state="complete", expanded=False)
                        st.rerun()
                    except Exception as e:
                        status.update(label="❌ 처방전 자동 분석 오류", state="error", expanded=True)
                        logger.warning("[AI_ERROR] rx_read %s", mask_secrets(e, 200))
                        st.error(f"처방전 자동 분석 오류: {describe_ai_error(e)}")

        render_rotation_controls("rx_rotate_deg", "last_rx_file_id", "rx")

    rx_raw_input = mask_sensitive_info(st.session_state.get("rx_drug_list", "")).strip()
    rx_drugs = []
    if rx_raw_input:
        for d_part in rx_raw_input.split(","):
            d_clean = d_part.strip()
            if d_clean and d_clean not in rx_drugs:
                rx_drugs.append(d_clean)

    rx_db_map = {}
    rx_match_map = {}
    all_rx_db_items = []
    for d_kw in rx_drugs:
        # 처방전·약봉투 약품명을 DB와 대조 — 영문 약자 변환 · 용량 우선 정렬 · 정확 일치 0건일 때만 1글자 오독 보정
        _rx_match_res = search_drug_name_by_rules(PILL_DB, d_kw, limit=5)
        matched_items = list(_rx_match_res.get("items") or [])
        rx_db_map[d_kw] = matched_items
        rx_match_map[d_kw] = {
            "similar_name": bool(_rx_match_res.get("similar_name")),
            "total_count": int(_rx_match_res.get("total_count") or 0),
        }
        all_rx_db_items.extend(matched_items)

    rx_rf_ids = set()
    _rx_conf_level, _rx_conf_text = calc_rx_confidence(rx_drugs, rx_db_map, rx_match_map)
    _rx_ai_r = st.session_state.get("rx_ai_read")
    _rx_status = _rx_ai_r.get("status") if isinstance(_rx_ai_r, dict) else None
    if isinstance(_rx_status, dict) and _rx_status.get("state") in ("unreadable", "partial"):
        render_rx_read_status(_rx_status, has_manual_drugs=bool(rx_drugs))
    if _rx_ai_r:
        # v1.4-T: 💊 낱알 1정 · 📦 다중 스캔과 같은 모양의 'AI 사진 판독 결과' 카드
        _rx_meta = []
        _rx_sec = fmt_ai_sec(_rx_ai_r.get("ai_ms"))
        if _rx_sec:
            _rx_meta.append(f"⏱ AI 판독 {_rx_sec}")
        _rx_meta.append("📄 처방전 판독 1회")
        if _rx_ai_r.get("drug_list_str", "") != rx_raw_input:
            _rx_meta.append("✏️ 약품 목록이 판독 후 수정됨")
        _rx_raw_display = _rx_ai_r.get("raw") or ""
        if isinstance(_rx_status, dict) and _rx_status.get("state") in ("unreadable", "partial"):
            _rx_raw_display = sanitize_rx_unsafe_claims(_rx_raw_display, _rx_status.get("state"))
        render_ai_read_card(
            _rx_conf_level,
            _rx_conf_text,
            build_rx_ai_read_rows(rx_drugs, rx_db_map, _rx_status if isinstance(_rx_status, dict) else None, rx_match_map),
            meta=" · ".join(_rx_meta),
            raw_text=_rx_raw_display,
            raw_title="📄 AI가 읽은 처방전 원문 보기",
        )
    elif rx_drugs:
        render_result_badge_row(_rx_conf_level, _rx_conf_text)

    if rx_drugs:
        rx_rf_ids = render_redflag_alerts(rx_drugs, all_rx_db_items, is_single_pill_tab=False, prefix="rx_rf") or set()

    if st.session_state["rx_analysis"]:
        _rx_brief_display = st.session_state["rx_analysis"]
        if isinstance(_rx_status, dict) and _rx_status.get("state") == "unreadable":
            # 판독 불가 상태에서는 저장된 요약과 무관하게 안전 안내문만 표시한다.
            _rx_brief_display = build_rx_guarded_summary(_rx_status)
        st.subheader("🩺 AI 현장 브리핑")
        st.caption("AI가 처방전 판독 결과와 식약처 DB 후보를 바탕으로 요약한 참고 브리핑입니다. 같은 규칙은 위 현장 필독 경고에서 이미 표시되어 중복 생략됩니다.")
        render_structured_briefing(_rx_brief_display, prefix="rx", skip_rule_ids=rx_rf_ids)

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
            _rx_sim = bool((rx_match_map.get(drug_kw) or {}).get("similar_name"))
            if items:
                header_badge = f"⚠️ 유사 이름 · 확인 필요 {len(items)}건" if _rx_sim else f"✅ {len(items)}건 매칭"
            else:
                header_badge = "⚠️ 미매칭"
            with st.expander(f"{idx}. {drug_kw} ({header_badge})", expanded=False):
                if items:
                    if _rx_sim:
                        render_confidence_badge(
                            "amber",
                            f"⚠️ {RX_PATH_SIMILAR_NAME} — 1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인",
                        )
                    render_mfds_cards(items, key_prefix=f"rx-{idx}")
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
    render_appendix_tab(apply_sample_tylenol, apply_sample_viagra, apply_sample_rx, apply_sample_photo)

st.session_state["_last_rendered_tab"] = selected_tab
