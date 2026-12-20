# -*- coding: utf-8 -*-
"""119 약물스캔 — 식약처 낱알 DB 로딩/검색 · 유사문자 보정 · 외형/분할선 매칭 · 확신도 판정.

의존: guidelines_data (정적 상수). DB 로드는 앱 시작 시 init_pill_db(base_dir)로 수행한다.
"""
import gzip
import json
import os
import re
import time

import streamlit as st

from guidelines_data import (
    COLOR_OPTIONS,
    COLOR_SYNONYM_MAP,
    FORM_OPTIONS,
    LINE_NONE,
    LINE_UNKNOWN,
    SHAPE_OPTIONS,
    UNKNOWN_STATE_LABELS,
)

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
PILL_DB = []
PILL_DB_BASELINE_DATE = "확인 불가"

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

def find_db_sample_item(keywords: list):
    for kw in keywords:
        kw_low = re.sub(r"\s+", "", kw).lower()
        for it in PILL_DB:
            if kw_low in it["_name_norm"] and (it["_pf_norm"] or it["_pb_norm"]):
                return it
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

def _pill_notes(items, limit: int = 50) -> list:
    return [str(it.get("_matched_note", "") or "") for it in (items or [])[:limit]]


def calc_pill_confidence(
    pill_items: list,
    total_count: int,
    front_clean: str,
    back_clean: str,
    color=None,
    shape=None,
    form=None,
    line=None,
    color2=None,
    is_strict_match=None,
    back_marked_none: bool = False,
):
    """식약처 낱알 DB 매칭 결과를 실제 대조 조건과 함께 3단계 확신도로 판정한다.

    - 후보가 1건이어도 한쪽 각인만으로 맞은 경우·유사문자 보정에만 의존한 경우·
      외형 조건이 충돌한 경우에는 green('확정에 가까움')을 주지 않는다.
    - green은 충분한 근거가 있을 때만:
        * 양면 각인(또는 한쪽 각인 + 반대면 '없음' 확인)이 확인됨
        * 각인 + 외형 조건이 함께 일치(strict)함
        * 추정 약품명이 DB 이름과 일치함
      (이때도 유사문자 보정만으로 맞은 경우·외형 충돌은 제외)
    반환: (level, 배지 문구)
    """
    items = pill_items or []
    total_n = max(int(total_count or 0), len(items))
    has_imprint = bool(front_clean or back_clean)
    line_norm = normalize_line_value(line)
    has_line = line_norm not in (None, LINE_UNKNOWN)
    vis_selected = [x for x in [color, shape, form] if x]
    if color2 and color2 != color:
        vis_selected.append(color2)
    sel_vis_count = len(vis_selected)
    has_visual = bool(sel_vis_count or has_line)

    if not has_imprint and not has_visual:
        return "red", "⚠️ 불확실 · 각인 미입력 — 앞·뒤 각인을 추가하세요"
    if total_n == 0:
        return "red", "⚠️ 불확실 · 일치 후보 없음 — 각인·외형을 다시 확인하세요"
    if not has_imprint:
        if total_n == 1:
            return "amber", "🔍 조건 일치 1건 · 각인 미입력 확인 필요"
        if total_n <= 5:
            return "amber", f"🔍 후보 {total_n}건 · 확인 필요"
        return "red", f"⚠️ 불확실 · 후보 {total_n}건 — 각인을 추가하세요"

    notes = _pill_notes(items)
    similar_applied = any("유사문자 보정" in n for n in notes)
    name_matched = any("추정 약품명 일치" in n for n in notes)
    line_matched = any("분할선 일치" in n for n in notes)
    if is_strict_match is None and sel_vis_count > 0:
        _n0 = notes[0] if notes else ""
        is_strict_match = bool("식약처 조건 일치" in _n0 and all(str(v) in _n0 for v in vis_selected))
    visual_conflict = bool(sel_vis_count > 0 and is_strict_match is False)
    back_none_conflict = bool(
        back_marked_none and not back_clean and any(it.get("_pb_norm") for it in items[:1])
    )
    line_conflict = False
    if has_line and items:
        try:
            line_conflict = (calc_mfds_line_match(items[0], line_norm) is False)
        except Exception:
            line_conflict = False

    both_sides_confirmed = bool(front_clean and back_clean) or bool(
        (front_clean or back_clean) and back_marked_none and not back_none_conflict
    )

    if total_n == 1:
        if similar_applied:
            if name_matched and not visual_conflict and not back_none_conflict:
                return "green", "✅ 확정에 가까움 · 유사문자 보정 + 추정 약품명 일치"
            return "amber", "🔍 유사문자 보정 일치 1건 · 원본 각인·외형 확인 필요"
        if visual_conflict:
            return "amber", "🔍 후보 1건 · 외형 조건 불일치 — 확인 필요"
        if back_none_conflict:
            return "amber", "🔍 후보 1건 · 뒷면 각인 불일치 — 확인 필요"
        if line_conflict:
            return "amber", "🔍 후보 1건 · 분할선 불일치 — 확인 필요"
        if both_sides_confirmed or (sel_vis_count > 0 and is_strict_match) or name_matched:
            return "green", "✅ 확정에 가까움 · DB 1건 일치"
        return "amber", "🔍 조건 일치 1건 · 외형/뒷면 확인 필요"

    if name_matched and not similar_applied and not visual_conflict and not back_none_conflict:
        return "green", "✅ 확정에 가까움 · 추정 약품명과 DB 이름 일치"
    if total_n <= 5:
        return "amber", f"🔍 후보 {total_n}건 · 확인 필요"
    if back_clean or (back_marked_none and not back_none_conflict):
        return "red", f"⚠️ 불확실 · 후보 {total_n}건 — 각인·외형 조건을 추가하세요"
    return "red", f"⚠️ 불확실 · 후보 {total_n}건 — 뒷면 각인을 추가하세요"


def build_pill_condition_summary(
    front_clean: str,
    back_clean: str,
    color=None,
    shape=None,
    form=None,
    line=None,
    color2=None,
    items: list = None,
    back_marked_none: bool = False,
) -> str:
    """결과 화면용 1줄 캡션: 대조한 조건 / 비어 있는 조건 / 유사문자 보정 여부."""
    matched = []
    missing = []
    if front_clean:
        matched.append(f"앞 각인 {front_clean}")
    else:
        missing.append("앞 각인")
    if back_clean:
        matched.append(f"뒤 각인 {back_clean}")
    elif back_marked_none:
        matched.append("뒤 각인 없음(확인)")
    else:
        missing.append("뒤 각인")
    if color:
        matched.append(f"색상 {color}")
    else:
        missing.append("색상")
    if color2 and color2 != color:
        matched.append(f"보조색 {color2}")
    if shape:
        matched.append(f"모양 {shape}")
    else:
        missing.append("모양")
    if form:
        matched.append(f"제형 {form}")
    else:
        missing.append("제형")
    line_norm = normalize_line_value(line)
    if line_norm == LINE_UNKNOWN:
        missing.append("분할선(모름)")
    elif line_norm:
        matched.append(f"분할선 {line_norm}")
    else:
        missing.append("분할선")

    notes = _pill_notes(items)
    if items:
        sim_txt = "적용 (0↔O/1↔I↔L/5↔S/8↔B)" if any("유사문자 보정" in n for n in notes) else "미적용"
    else:
        sim_txt = "해당 없음 (후보 0건)"
    matched_txt = " · ".join(matched) if matched else "없음"
    missing_txt = ", ".join(missing) if missing else "없음"
    return f"🧾 대조 조건: {matched_txt} · 비어 있음: {missing_txt} · 유사문자 보정: {sim_txt}"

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




def init_pill_db(base_dir: str = None):
    """앱 시작(base_dir)에 맞춰 식약처 낱알 DB를 로드하고 기준일을 계산한다."""
    global BASE_DIR, PILL_DB, PILL_DB_BASELINE_DATE
    if base_dir:
        BASE_DIR = base_dir
    PILL_DB = load_local_pill_db()
    PILL_DB_BASELINE_DATE = get_pill_db_baseline_date()
    return PILL_DB
