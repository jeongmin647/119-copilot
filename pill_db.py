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

# 유사문자 혼동 그룹 (v2.21 확장: H↔N↔M · E↔F · C↔G · U↔V · P↔R 추가)
CONFUSABLE_CHAR_GROUPS = {
    "0": ["O"], "O": ["0"],
    "1": ["I", "L"], "I": ["1", "L"], "L": ["1", "I"],
    "8": ["B"], "B": ["8"],
    "5": ["S"], "S": ["5"],
    "2": ["Z"], "Z": ["2"],
    "H": ["N", "M"], "N": ["H", "M"], "M": ["H", "N"],
    "E": ["F"], "F": ["E"],
    "C": ["G"], "G": ["C"],
    "U": ["V"], "V": ["U"],
    "P": ["R"], "R": ["P"],
}
CONFUSABLE_LEGEND = "0↔O/1↔I↔L/5↔S/8↔B/2↔Z/H↔N↔M/E↔F/C↔G/U↔V/P↔R"


def to_similar_imprint(text: str) -> str:
    """혼동 문자를 대표 문자로 치환한 유사 각인 키를 만든다.

    - 0→O, 1/L→I, 5→S, 8→B, 2/Z→Z, N/M→H, F→E, G→C, V→U, R→P
    """
    cleaned = clean_imprint_key(text)
    if not cleaned:
        return ""
    trans_table = str.maketrans({
        "0": "O",
        "1": "I",
        "L": "I",
        "5": "S",
        "8": "B",
        "2": "Z",
        "N": "H",
        "M": "H",
        "F": "E",
        "G": "C",
        "V": "U",
        "R": "P",
    })
    return cleaned.translate(trans_table)


def single_char_confusable_variants(s: str, max_variants: int = 24) -> list:
    """한 글자만 혼동 그룹 문자로 바꾼 후보 각인 목록 (원본 제외 · 순서 유지).

    · AI가 잘못 읽은 각인을 1글자씩 치환해 자동 재검색할 때 쓴다 (예: NVR → HVR).
    """
    if not s:
        return []
    out = []
    seen = set()
    chars = list(s)
    for i, orig in enumerate(chars):
        for alt in CONFUSABLE_CHAR_GROUPS.get(orig, []):
            if alt == orig:
                continue
            chars[i] = alt
            v = "".join(chars)
            if v != s and v not in seen:
                seen.add(v)
                out.append(v)
                if len(out) >= max_variants:
                    return out
        chars[i] = orig
    return out


def _confusable_variants(s: str, max_variants: int = 24) -> list:
    """한쪽 각인에서 혼동 그룹 문자를 바꿔 만드는 변형 후보 (원본 제외 · 바뀐 글자 수 적은 순)."""
    if not s:
        return []
    positions = [i for i, ch in enumerate(s) if ch in CONFUSABLE_CHAR_GROUPS]
    if not positions:
        return []
    out = []
    seen = set()

    def dfs(start_pos, remaining, chars):
        if remaining == 0:
            v = "".join(chars)
            if v != s and v not in seen:
                seen.add(v)
                out.append(v)
            return len(out) >= max_variants
        for pi in range(start_pos, len(positions)):
            idx = positions[pi]
            orig = chars[idx]
            for alt in CONFUSABLE_CHAR_GROUPS.get(orig, []):
                if alt == orig:
                    continue
                chars[idx] = alt
                if dfs(pi + 1, remaining - 1, chars):
                    chars[idx] = orig
                    return True
                chars[idx] = orig
        return False

    for k in range(1, len(positions) + 1):
        if dfs(0, k, list(s)):
            break
    return out


def _char_diff_count(a: str, b: str) -> int:
    if a == b:
        return 0
    n = min(len(a), len(b))
    d = abs(len(a) - len(b))
    for i in range(n):
        if a[i] != b[i]:
            d += 1
    return d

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
        # v2.21 — 각인 원문에 '분할선' 문자가 들어 있는지 (예: 'H분할선3' → True, 'H3' → False)
        it["_pf_lineword"] = "분할선" in pf
        it["_pb_lineword"] = "분할선" in pb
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

def search_local_pill_db(front_txt: str, back_txt: str, color_val, shape_val, form_val, line_val, name_hint: str = "", return_total: bool = False, color2_val=None, allow_similar: bool = True):
    """식약처 낱알 DB 검색.

    - name_hint(AI 추정 약품명)와 ITEM_NAME이 부분 일치하는 항목을 정렬 최우선으로 부스트한다.
    - 상한을 20건에서 PILL_DB_RESULT_MAX(100)건으로 늘려 정답이 20건 밖으로 밀려 사라지지 않게 한다.
    - return_total=True면 (items, is_strict_match, 전체건수) 3-튜플을 반환한다(기본은 기존과 동일한 2-튜플).
    - v2.21: 각인 정규화 시 '분할선' 문자를 제거한 형태(예: H분할선3 → H3)로 전체 DB를 공통 매칭하고,
      분할선 조건에 따라 정렬 우선순위를 조정한다.
        * 분할선 있음(-형/+형/기타/분할선있음) 선택 → 실제 분할선이 있거나 DB 각인에 '분할선'이 포함된 약을 상위로
        * 분할선 없음/미선택/모름 → 순수 각인 일치(H3)를 상위로, '분할선' 제거 보정에 의존한 일치(H분할선3)는 하위로
    - allow_similar=False면 유사문자(혼동 그룹) 보정 일치(rank 3)를 제외한다 (AI 오인식 자동 보정용).
    """
    # v2.21 — 분할선 '있음' 계열(-형/+형/기타/분할선있음)을 선택했는지
    line_norm_preview = normalize_line_value(line_val)
    prefers_imprint_lineword = line_norm_preview not in (None, LINE_UNKNOWN, LINE_NONE)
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

    def _all_pure_match(target_list, side_pairs):
        for t in target_list:
            if not any((t in s) and (not lw) for s, lw in side_pairs):
                return False
        return True

    for item in PILL_DB:
        pf = item["_pf_norm"]
        pb = item["_pb_norm"]
        pf_lw = bool(item.get("_pf_lineword", False))
        pb_lw = bool(item.get("_pb_lineword", False))
        side_pairs = [(s, lw) for s, lw in [(pf, pf_lw), (pb, pb_lw)] if s]
        sides = [s for s, _ in side_pairs]

        pf_s = item["_pf_sim"]
        pb_s = item["_pb_sim"]
        sim_pairs = [(s, lw) for s, lw in [(pf_s, pf_lw), (pb_s, pb_lw)] if s]
        sim_sides = [s for s, _ in sim_pairs]

        if targets:
            exact_sub = all(any(t in s for s in sides) for t in targets)
            sim_sub = allow_similar and (not exact_sub) and all(any(t in s for s in sim_sides) for t in sim_targets)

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

            # v2.21 — 순수 각인 일치(분할선 단어 제거 보정에 의존하지 않음) 여부
            pure_match = _all_pure_match(targets, side_pairs) if exact_sub else _all_pure_match(sim_targets, sim_pairs)

            hits = calc_mfds_visual_hits(item, color_val, shape_val, form_val, None, color2_val=color2_val)
            line_penalty, line_hit = line_penalty_of(item)
            name_boost = name_hint_boost(item)
            # v2.21 — 분할선 유무에 따른 정렬 우선순위 (0 = 우선, 1 = 후순위)
            imprint_lineword = pf_lw or pb_lw
            if prefers_imprint_lineword:
                line_word_penalty = 0 if (line_hit is True or imprint_lineword) else 1
            else:
                line_word_penalty = 0 if pure_match else 1
            item_copy = dict(item)
            notes = []
            if rank == 3:
                _legend = globals().get("CONFUSABLE_LEGEND", "0↔O/1↔I↔L/5↔S/8↔B/2↔Z/H↔N↔M/E↔F/C↔G/U↔V/P↔R")
                notes.append(f"유사문자 보정 일치({_legend})")
            if hits:
                notes.append(f"식약처 조건 일치 ({', '.join(hits)})")
            if line_hit is True:
                notes.append("분할선 일치")
            if name_boost == 0:
                notes.append("추정 약품명 일치")
            if notes:
                item_copy["_matched_note"] = " · ".join(notes)

            # 분할선은 감점으로만 반영(사라지지 않음) · v2.21: 분할선 유무 정렬 보정을 rank 다음에 반영
            sort_key = (name_boost, rank, line_word_penalty, -len(hits), line_penalty, len(item.get("ITEM_NAME", "")))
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
                strict_matches.append(((name_boost, 0, 0, -len(hits), line_penalty, len(item.get("ITEM_NAME", ""))), item_copy))

    if strict_matches:
        strict_matches.sort(key=lambda x: x[0])
        total_count = len(strict_matches)
        out_items = [x[1] for x in strict_matches[:PILL_DB_RESULT_MAX]]
        return (out_items, True, total_count) if return_total else (out_items, True)

    fallback_matches.sort(key=lambda x: x[0])
    total_count = len(fallback_matches)
    out_items = [x[1] for x in fallback_matches[:PILL_DB_RESULT_MAX]]
    return (out_items, False, total_count) if return_total else (out_items, False)


def _has_exact_full_imprint_match(items, front: str, back: str) -> bool:
    """결과 후보 중 양쪽(또는 한쪽) 각인이 후보 각인과 완전히 같은 항목이 있는지."""
    for it in items or []:
        pf = it.get("_pf_norm", "")
        pb = it.get("_pb_norm", "")
        if front and back:
            if (pf == front and pb == back) or (pf == back and pb == front):
                return True
        elif front:
            if pf == front or pb == front:
                return True
        elif back:
            if pf == back or pb == back:
                return True
    return False


def suggest_confusable_imprints(front_txt: str = "", back_txt: str = "", color=None, shape=None, form=None, line=None, color2=None, limit: int = 3) -> list:
    """1탭 유사 각인 보정 제안 — 사용자 입력 각인의 혼동 문자를 DB 각인으로 바꿔 본 유효 변형을 찾는다.

    - DB 각인에 '정확히' 들어맞는 변형만 제안한다 (유사문자 보정에만 의존하는 변형 제외).
    - 현재 선택된 색상·모양·제형·분할선 조건을 함께 적용한 결과 건수를 담는다.
    - 바뀐 글자 수가 적은 순, 같으면 결과가 적고 구체적인 순으로 정렬한다.
    - H↔N↔M · E↔F · C↔G · U↔V · P↔R 확장 혼동 그룹을 포함한다.
    """
    if not PILL_DB or limit <= 0:
        return []
    f_norm = clean_imprint_key(front_txt)
    b_norm = clean_imprint_key(back_txt)
    if not f_norm and not b_norm:
        return []

    f_list = [""] if not f_norm else [f_norm] + _confusable_variants(f_norm)
    b_list = [""] if not b_norm else [b_norm] + _confusable_variants(b_norm)

    max_pairs = 60
    pairs = []
    for i in range(1, len(f_list)):
        if len(pairs) >= max_pairs:
            break
        pairs.append((f_list[i], b_norm))
    for j in range(1, len(b_list)):
        if len(pairs) >= max_pairs:
            break
        pairs.append((f_norm, b_list[j]))
    for i in range(1, len(f_list)):
        for j in range(1, len(b_list)):
            if len(pairs) >= max_pairs:
                break
            pairs.append((f_list[i], b_list[j]))
        if len(pairs) >= max_pairs:
            break
    if not pairs:
        return []

    imprint_pairs = [(it.get("_pf_norm", ""), it.get("_pb_norm", "")) for it in PILL_DB]
    exact_candidates = []
    for vf, vb in pairs:
        targets = [t for t in (vf, vb) if t]
        hits = 0
        for pf, pb in imprint_pairs:
            ok = True
            for t in targets:
                if not ((pf and t in pf) or (pb and t in pb)):
                    ok = False
                    break
            if ok:
                hits += 1
        if hits == 0:
            continue
        diff = _char_diff_count(f_norm, vf) + _char_diff_count(b_norm, vb)
        exact_candidates.append((vf, vb, hits, diff))
    if not exact_candidates:
        return []
    exact_candidates.sort(key=lambda c: (c[3], c[2]))

    out = []
    seen_pairs = set()
    for vf, vb, _, _ in exact_candidates:
        if len(out) >= limit:
            break
        items, is_strict, total = search_local_pill_db(
            vf, vb, color, shape, form, line, name_hint="", return_total=True, color2_val=color2,
        )
        if int(total or 0) == 0:
            continue
        if (vf, vb) in seen_pairs:
            continue
        seen_pairs.add((vf, vb))
        label = f"{vf} / {vb}" if (vf and vb) else (vf or vb)
        out.append({
            "front": vf,
            "back": vb,
            "label": label,
            "total": int(total),
            "is_strict": bool(is_strict),
        })
    return out


def find_auto_corrected_imprint_match(front_txt: str = "", back_txt: str = "", color=None, shape=None, form=None, line=None, color2=None, name_hint: str = "", max_candidates: int = 48):
    """AI 각인 오인식 자동 보정 — 원래 각인으로 DB 0건 + 각인 2글자 이상이면
    혼동 그룹(H↔N↔M · O↔0 · I↔1↔L · B↔8 · 5↔S · 2↔Z · E↔F · C↔G · U↔V · P↔R)으로
    1글자씩 치환한 후보 각인으로 DB를 자동 재검색한다.

    반환: None 또는 {
        'from_front', 'from_back', 'to_front', 'to_back',
        'items', 'is_strict_match', 'total_count', 'label' (예: 'NVR → HVR')
    }
    """
    if not PILL_DB:
        return None
    f_norm = clean_imprint_key(front_txt)
    b_norm = clean_imprint_key(back_txt)
    if not f_norm and not b_norm:
        return None
    if len(f_norm) < 2 and len(b_norm) < 2:
        return None

    f_vars = single_char_confusable_variants(f_norm) if len(f_norm) >= 2 else []
    b_vars = single_char_confusable_variants(b_norm) if len(b_norm) >= 2 else []

    candidates = []
    seen = set()

    def add(f, b):
        if len(candidates) >= max_candidates:
            return
        if f == f_norm and b == b_norm:
            return
        key = (f, b)
        if key in seen:
            return
        seen.add(key)
        candidates.append(key)

    for v in f_vars:
        add(v, b_norm)
    for v in b_vars:
        add(f_norm, v)
    for fv in f_vars:
        for bv in b_vars:
            add(fv, bv)
    if not candidates:
        return None

    imprint_pairs = [(it.get("_pf_norm", ""), it.get("_pb_norm", "")) for it in PILL_DB]

    def has_exact_hit(cf, cb):
        targets = [t for t in (cf, cb) if t]
        for pf, pb in imprint_pairs:
            ok = True
            for t in targets:
                if not ((pf and t in pf) or (pb and t in pb)):
                    ok = False
                    break
            if ok:
                return True
        return False

    best = None
    best_exact_full = False
    best_strict = False
    best_count = 0
    for cf, cb in candidates:
        if not has_exact_hit(cf, cb):
            continue
        items, strict, total = search_local_pill_db(
            cf, cb, color, shape, form, line,
            name_hint=name_hint, return_total=True, color2_val=color2, allow_similar=False,
        )
        if int(total or 0) == 0:
            continue
        exact_full = _has_exact_full_imprint_match(items, cf, cb)
        if best is None:
            better = True
        elif exact_full != best_exact_full:
            better = bool(exact_full)
        elif bool(strict) != best_strict:
            better = bool(strict)
        else:
            better = int(total) < best_count
        if better:
            best = (cf, cb, items, bool(strict), int(total))
            best_exact_full = bool(exact_full)
            best_strict = bool(strict)
            best_count = int(total)
    if best is None:
        return None

    cf, cb, items, strict, total = best
    front_changed = cf != f_norm
    back_changed = cb != b_norm
    if front_changed and back_changed:
        label = f"앞 {f_norm} → {cf} · 뒤 {b_norm} → {cb}"
    elif front_changed:
        label = f"{f_norm} → {cf}"
    else:
        label = f"{b_norm} → {cb}"
    return {
        "from_front": f_norm,
        "from_back": b_norm,
        "to_front": cf,
        "to_back": cb,
        "items": items,
        "is_strict_match": strict,
        "total_count": total,
        "label": label,
    }


# ==========================================
# 약품명 매칭 규칙 — 모바일 앱(pill_engine.dart)의 처방전·약품명 검색 규칙을 파이썬으로 이식
#  ① 영문 알파벳 약자 → 한글 발음 표기 변환 (PMS→피엠에스 · JW→제이더블유 · SK→에스케이 · KT&G→케이티앤지)
#  ② 한글 발음 표기 ↔ 영문 약자 정규 키 대조 (rx_canonical_name_key)
#  ③ 용량 단위 통일(mg→밀리그램) · 용량 명시 시 해당 용량 우선 정렬
#  ④ 정확(정규화) 일치 0건일 때만 한글 초/중/종성 분해 모음 1자 오독 보정
#     → 결과는 항상 similar_name=True ('유사 이름 · 확인 필요', 절대 '이름 일치'로 표시하지 않음)
# ==========================================
RX_PATH_NAME = "이름 일치"
RX_PATH_SIMILAR_NAME = "유사 이름 · 확인 필요"

# 영문 알파벳 한 글자 → 한글 발음 표기
RX_LATIN_LETTER_TO_KOREAN = {
    "a": "에이", "b": "비", "c": "씨", "d": "디", "e": "이", "f": "에프",
    "g": "지", "h": "에이치", "i": "아이", "j": "제이", "k": "케이", "l": "엘",
    "m": "엠", "n": "엔", "o": "오", "p": "피", "q": "큐", "r": "알", "s": "에스",
    "t": "티", "u": "유", "v": "브이", "w": "더블유", "x": "엑스", "y": "와이", "z": "제트",
}

# 한글 발음 표기 → 영문 알파벳 한 글자 (역변환 · 긴 표기부터 검사)
RX_KOREAN_LETTER_TO_LATIN = {
    "에이": "a", "비": "b", "씨": "c", "디": "d", "이": "e", "에프": "f",
    "지": "g", "에이치": "h", "아이": "i", "제이": "j", "케이": "k", "엘": "l",
    "엠": "m", "엔": "n", "오": "o", "피": "p", "큐": "q", "알": "r", "에스": "s",
    "티": "t", "유": "u", "브이": "v", "더블유": "w", "엑스": "x", "와이": "y", "제트": "z",
}
_RX_KOREAN_LETTER_KEYS = sorted(RX_KOREAN_LETTER_TO_LATIN.keys(), key=len, reverse=True)

# 일반 글자 변환으로 표현되지 않는 영문 약자 ↔ 한글 표기 예외
_RX_SPECIAL_LATIN_ABBREV_TO_KOREAN = {"ktg": "케이티앤지"}
_RX_SPECIAL_KOREAN_ABBREV_TO_LATIN = {"케이티앤지": "ktg", "케이티지": "ktg"}

_RX_MG_RE = re.compile(r"([0-9.]+)(mg|㎎)")
_RX_MCG_RE = re.compile(r"([0-9.]+)(mcg|㎍)")
_RX_ML_RE = re.compile(r"([0-9.]+)(ml|㎖)")
_RX_G_RE = re.compile(r"([0-9.]+)g")
_RX_LATIN_RUN_RE = re.compile(r"[a-z]+")
_RX_FORM_WORD_RE = re.compile(
    r"(필름코팅정|당의정|나정|서방정|장용정|구강붕해정|츄어블정|연질캡슐|경질캡슐|정|캡슐|시럽|산|액)(?=[0-9]|$)"
)
_RX_CORE_DOSE_RE = re.compile(
    r"\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)?(?:밀리그램|마이크로그램|밀리리터|그램|%)"
)
_RX_STRIP_DOSE_RE = re.compile(
    r"\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|마이크로그람|mg|㎎|mcg|㎍|ml|㎖|g)\b.*$",
    re.IGNORECASE,
)
_RX_DOSE_TOKEN_RE = re.compile(
    r"(\d+(?:\.\d+)?)\s*(?:/\s*)?(\d+(?:\.\d+)?)?\s*"
    r"(밀리그램|밀리그람|마이크로그램|마이크로그람|그램|그람|밀리리터|mg|mcg|㎍|㎎|㎖|g|ml|%)",
    re.IGNORECASE,
)
_HANGUL_SYLLABLE_BASE = 0xAC00
_HANGUL_SYLLABLE_LAST = 0xD7A3

# 혼동 모음(중성) 그룹 (ㅣ↔ㅏ↔ㅓ↔ㅕ↔ㅑ · ㅗ↔ㅜ↔ㅛ↔ㅠ · ㅐ↔ㅔ↔ㅒ↔ㅖ · ㅚ↔ㅙ↔ㅞ 등)
# 중성 인덱스: 0:ㅏ 1:ㅐ 2:ㅑ 3:ㅒ 4:ㅓ 5:ㅔ 6:ㅕ 7:ㅖ 8:ㅗ 9:ㅘ 10:ㅙ 11:ㅚ 12:ㅛ
#              13:ㅜ 14:ㅝ 15:ㅞ 16:ㅟ 17:ㅠ 18:ㅡ 19:ㅢ 20:ㅣ
_RX_VOWEL_CONFUSION_GROUPS = [
    [20, 0, 4, 6, 2],   # ㅣ ↔ ㅏ ↔ ㅓ ↔ ㅕ ↔ ㅑ
    [8, 13, 12, 17],    # ㅗ ↔ ㅜ ↔ ㅛ ↔ ㅠ
    [1, 5, 3, 7],       # ㅐ ↔ ㅔ ↔ ㅒ ↔ ㅖ
    [18, 4, 20],        # ㅡ ↔ ㅓ ↔ ㅣ
    [11, 10, 15],       # ㅚ ↔ ㅙ ↔ ㅞ
    [9, 10, 14, 15],    # ㅘ ↔ ㅙ ↔ ㅝ ↔ ㅞ
    [16, 20],           # ㅟ ↔ ㅣ
    [19, 20, 1, 5],     # ㅢ ↔ ㅣ ↔ ㅐ ↔ ㅔ
]


def _normalize_rx_base(s) -> str:
    """괄호 성분명 제거 · 공백 제거 · 소문자 · 기호 제거 · 용량 단위 통일(밀리그람→밀리그램, mg→밀리그램)."""
    x = str(s or "").split("(")[0].strip().lower()
    x = re.sub(r"\s+", "", x)
    x = x.replace("&", "")  # KT&G → ktg
    x = x.replace("밀리그람", "밀리그램")
    x = x.replace("마이크로그람", "마이크로그램")
    x = _RX_MG_RE.sub(r"\1밀리그램", x)
    x = _RX_MCG_RE.sub(r"\1마이크로그램", x)
    x = _RX_ML_RE.sub(r"\1밀리리터", x)
    x = _RX_G_RE.sub(r"\1그램", x)
    return x


def _rx_latin_run_to_korean(m) -> str:
    run = m.group(0)
    special = _RX_SPECIAL_LATIN_ABBREV_TO_KOREAN.get(run)
    if special:
        return special
    return "".join(RX_LATIN_LETTER_TO_KOREAN.get(c, c) for c in run)


def normalize_rx_drug_name(s) -> str:
    """약품명 비교용 정규화: 괄호 성분명 제거 · 공백 제거 · 소문자 · 용량 단위 통일.

    영문 약자(알파벳 연속)를 한글 발음 표기로 자동 변환 (PMS→피엠에스, KT&G→케이티앤지).
    """
    x = _normalize_rx_base(s)
    return _RX_LATIN_RUN_RE.sub(_rx_latin_run_to_korean, x)


def rx_canonical_name_key(s) -> str:
    """영문 약자 ↔ 한글 표기를 같은 기준으로 비교하기 위한 정규 키.

    - 한글 발음 표기 연속 2글자 이상(피엠에스·에스케이·엘지 등)을 영문으로 되돌리고 영문은 소문자로 유지한다.
      'PMS리스페리돈정 0.5mg' · 'pms 리스페리돈정 0.5mg' · '피엠에스리스페리돈정0.5밀리그램' → 같은 키
    """
    x = _normalize_rx_base(s)
    for ko, en in _RX_SPECIAL_KOREAN_ABBREV_TO_LATIN.items():
        if ko in x:
            x = x.replace(ko, en)
    out = []
    i = 0
    n = len(x)
    while i < n:
        j = i
        latin = []
        while j < n:
            matched = None
            for k in _RX_KOREAN_LETTER_KEYS:
                if x.startswith(k, j):
                    matched = k
                    break
            if matched is None:
                break
            latin.append(RX_KOREAN_LETTER_TO_LATIN[matched])
            j += len(matched)
        if len(latin) >= 2:
            out.append("".join(latin))
            i = j
        elif j > i:
            # 1글자짜리 발음 표기는 원문 유지 (에이·에이치 같은 표기를 쪼개지 않는다)
            out.append(x[i:j])
            i = j
        else:
            out.append(x[i])
            i += 1
    return "".join(out)


def _strip_form_words(normalized: str) -> str:
    """제형 접미사(정 · 캡슐 등)를 떼어 비교하기 위한 정규화: 제형 단어가 숫자 앞/끝에 붙은 경우만 제거."""
    return _RX_FORM_WORD_RE.sub("", normalized)


def _rx_core_match_key(canonical_key: str) -> str:
    """정규 키에서 용량 표기(예: 0.5밀리그램 · 16/12.5밀리그램 · 5%)와 제형 접미사를 뗀 핵심 키."""
    x = _RX_CORE_DOSE_RE.sub("", canonical_key)
    return _strip_form_words(x)


def strip_rx_dose(raw: str) -> str:
    """용량 표기(숫자 + 단위)를 떼어 낸 이름. 예: '타이레놀정500밀리그램' → '타이레놀정', '타이레놀 500mg' → '타이레놀'."""
    s = str(raw or "").split("(")[0].strip()
    return _RX_STRIP_DOSE_RE.sub("", s).strip()


def _rx_dose_unit_class(unit: str) -> str:
    u = str(unit or "").lower()
    if u in ("mg", "밀리그램", "밀리그람", "㎎"):
        return "mg"
    if u in ("mcg", "마이크로그램", "마이크로그람", "㎍"):
        return "mcg"
    if u in ("g", "그램", "그람"):
        return "g"
    if u in ("ml", "밀리리터", "㎖"):
        return "ml"
    if u == "%":
        return "%"
    return u


def _rx_canonical_num(raw: str) -> str:
    try:
        v = float(raw)
    except (TypeError, ValueError):
        return raw
    if v == int(v):
        return str(int(v))
    return str(v)


def dose_tokens_of(text) -> list:
    """문자열에 적힌 함량 토큰을 정규화한다 (예: '500mg' → '500mg', '16/12.5밀리그램' → ['16mg','12.5mg'])."""
    out = []
    for m in _RX_DOSE_TOKEN_RE.finditer(str(text or "")):
        unit = _rx_dose_unit_class(m.group(3) or "")
        n1 = _rx_canonical_num(m.group(1))
        tok1 = f"{n1}{unit}"
        if tok1 not in out:
            out.append(tok1)
        g2 = m.group(2)
        if g2:
            n2 = _rx_canonical_num(g2)
            tok2 = f"{n2}{unit}"
            if tok2 not in out:
                out.append(tok2)
    return out


def _is_hangul_syllable(ch: str) -> bool:
    if not ch or len(ch) != 1:
        return False
    c = ord(ch)
    return _HANGUL_SYLLABLE_BASE <= c <= _HANGUL_SYLLABLE_LAST


def _hangul_parts_of(ch: str):
    """한글 음절을 초성(0~18) · 중성(0~20) · 종성(0~27)으로 분해한다."""
    if not ch or len(ch) != 1:
        return None
    c = ord(ch)
    if c < _HANGUL_SYLLABLE_BASE or c > _HANGUL_SYLLABLE_LAST:
        return None
    idx = c - _HANGUL_SYLLABLE_BASE
    return (idx // 588, (idx % 588) // 28, idx % 28)


def _rx_is_confused_vowel_pair(a: int, b: int) -> bool:
    if a == b:
        return False
    for g in _RX_VOWEL_CONFUSION_GROUPS:
        if a in g and b in g:
            return True
    return False


def _rx_fuzzy_tier(a: str, b: str) -> int:
    """유사 이름 보정 티어. 0 = 같은 초성·종성에서 혼동 모음(중성)만 1자 다름(모든 자음 일괄),
    1 = 기존 편집거리 1(한글 1글자 치환·삽입·삭제), -1 = 보정 대상 아님.
    """
    if a == b:
        return -1  # 정확 일치는 정확 일치 단계에서 찾는다
    la = len(a)
    lb = len(b)
    if abs(la - lb) > 1:
        return -1
    if la == lb:
        diff = -1
        for i in range(la):
            if a[i] != b[i]:
                if diff >= 0:
                    return -1
                diff = i
        if diff < 0:
            return -1
        pa = _hangul_parts_of(a[diff])
        pb = _hangul_parts_of(b[diff])
        if pa is None or pb is None:
            return -1
        if pa[0] == pb[0] and pa[2] == pb[2] and pa[1] != pb[1]:
            # 같은 초성·종성 · 중성(모음)만 다르면 모든 자음에서 허용 (혼동 모음 그룹은 최우선)
            return 0 if _rx_is_confused_vowel_pair(pa[1], pb[1]) else 1
        return 1  # 기존 편집거리 1 (한글 1글자 치환 · 자음/종성 차이 포함)
    short, long = (a, b) if la < lb else (b, a)
    i = 0
    j = 0
    skipped = False
    while i < len(short) and j < len(long):
        if short[i] == long[j]:
            i += 1
            j += 1
            continue
        if skipped:
            return -1
        if not _is_hangul_syllable(long[j]):
            return -1
        skipped = True
        j += 1
    if not skipped and j < len(long):
        if not _is_hangul_syllable(long[j]):
            return -1
    return 1


# DB 목록별 정규 키 캐시 — 25,551건을 매번 변환하지 않는다.
_RX_KEY_CACHE = {"db": None, "canonical": [], "canonical_stripped": [], "canonical_core": []}


def _rx_keys_of(db):
    if _RX_KEY_CACHE["db"] is db and len(_RX_KEY_CACHE["canonical"]) == len(db):
        return _RX_KEY_CACHE
    canonical = []
    stripped = []
    core = []
    for it in db:
        k = rx_canonical_name_key(it.get("ITEM_NAME") or "")
        canonical.append(k)
        stripped.append(_strip_form_words(k))
        core.append(_rx_core_match_key(k))
    _RX_KEY_CACHE.update({
        "db": db,
        "canonical": canonical,
        "canonical_stripped": stripped,
        "canonical_core": core,
    })
    return _RX_KEY_CACHE


def _rx_norm_name_of(item) -> str:
    v = item.get("_rx_norm_name")
    if v is None:
        v = normalize_rx_drug_name(item.get("ITEM_NAME") or "")
        item["_rx_norm_name"] = v
    return v


def _rx_norm_stripped_of(item) -> str:
    v = item.get("_rx_norm_stripped")
    if v is None:
        v = _strip_form_words(_rx_norm_name_of(item))
        item["_rx_norm_stripped"] = v
    return v


def _empty_name_result() -> dict:
    return {"items": [], "total_count": 0, "similar_name": False}


def _search_drug_by_name_full(db, drug_query: str, limit: int = 4) -> dict:
    """약품명·성분명 부분 일치 검색 (기존 search_local_drug_by_name 의 규칙)."""
    if not db or not drug_query:
        return _empty_name_result()
    q_full = re.sub(r"\s+", "", str(drug_query)).lower()
    q_short = re.sub(r"\s+", "", simplify_drug_keyword(str(drug_query))).lower()
    keywords = [q_full] if q_full == q_short else [q_full, q_short]

    matched = []
    order = 0
    for kw in keywords:
        if not kw:
            continue
        for item in db:
            nm = item.get("_name_norm")
            if nm is None:
                nm = re.sub(r"\s+", "", str(item.get("ITEM_NAME") or "")).lower()
            if kw in nm:
                rank = 0 if nm.startswith(kw) else 1
                matched.append(((rank, len(nm), order), item))
                order += 1
        if matched:
            break
    matched.sort(key=lambda x: x[0])
    return {
        "items": [x[1] for x in matched[:limit]],
        "total_count": len(matched),
        "similar_name": False,
    }


def _search_rx_by_name_canonical(db, query: str, limit: int = 40) -> dict:
    """영문↔한글 약자·용량 단위·괄호 차이까지 정규 키로 맞추는 이름 대조."""
    q_key = rx_canonical_name_key(query)
    if not q_key:
        return _empty_name_result()
    keys = _rx_keys_of(db)["canonical"]
    matched = []
    for i, item in enumerate(db):
        k = keys[i]
        if q_key not in k:
            continue
        rank = 0 if k.startswith(q_key) else 1
        matched.append(((rank, len(k), i), item))
    matched.sort(key=lambda x: x[0])
    return {
        "items": [x[1] for x in matched[:limit]],
        "total_count": len(matched),
        "similar_name": False,
    }


def _rx_dose_matches_for_fuzzy(query_raw: str, item) -> bool:
    """유사 이름 보정에서 입력 약품명 용량과 DB 품목 용량이 맞는지."""
    q_doses = dose_tokens_of(query_raw)
    if not q_doses:
        return True
    item_doses = dose_tokens_of(item.get("ITEM_NAME") or "")
    return all(t in item_doses for t in q_doses)


def _search_rx_drug_name_fuzzy(db, raw: str, limit: int = 5) -> dict:
    """정확(정규화) 일치 0건일 때만 실행하는 유사 이름 1글자 오독 보정 (Fuzzy fallback).

    - 보수적 조건: 약품명 핵심 길이 4자 이상, 편집거리 1 이하(한글 1자 · 모든 자음의 중성 모음 오독 포함),
      용량 토큰 일치, 괄호 성분명 제외.
    - 결과는 항상 similar_name=True → 호출부에서 '유사 이름 · 확인 필요'로 표시(절대 '이름 일치'로 표시하지 않음).
    """
    q_full_key = rx_canonical_name_key(raw)
    q_stripped_key = _strip_form_words(q_full_key)
    q_core_key = _rx_core_match_key(q_full_key)
    # 보수적 조건 — 용량·제형을 뗀 제품명 핵심이 4자 이상이어야 한다.
    if len(q_core_key) < 4 or len(q_full_key) < 4:
        return _empty_name_result()
    keys = _rx_keys_of(db)
    hits = []
    for i, item in enumerate(db):
        if not _rx_dose_matches_for_fuzzy(raw, item):
            continue
        k = keys["canonical"][i]
        if len(k) < 4:
            continue
        tier = _rx_fuzzy_tier(q_full_key, k)
        if tier < 0 and len(q_stripped_key) >= 4:
            # 제형 접미사(정 등)가 빠진 검색어 보정 (예: 'PMS리스페라돈 0.5mg' → '...리스페리돈정0.5밀리그램')
            tier = _rx_fuzzy_tier(q_stripped_key, keys["canonical_stripped"][i])
        if tier < 0:
            # 용량 표기가 없는 검색어도 핵심 이름으로 비교 (예: '피엠에스리스페라돈' → '피엠에스리스페리돈정...')
            k_core = keys["canonical_core"][i]
            if len(k_core) >= 4:
                tier = _rx_fuzzy_tier(q_core_key, k_core)
        if tier < 0:
            continue
        length_penalty = 0 if len(k) == len(q_full_key) else 1
        hits.append((tier, length_penalty, i, item))
    if not hits:
        return _empty_name_result()
    hits.sort(key=lambda x: (x[0], x[1], x[2]))
    return {
        "items": [x[3] for x in hits[:limit]],
        "total_count": len(hits),
        "similar_name": True,
    }


def _rerank_rx_candidates(raw: str, res: dict, limit: int) -> dict:
    """후보 목록을 입력 약품명과의 유사도 순 · 용량 일치 우선으로 다시 정렬한다."""
    items = res.get("items") or []
    if len(items) <= 1:
        return {
            "items": list(items[:limit]),
            "total_count": res.get("total_count", len(items)),
            "similar_name": bool(res.get("similar_name", False)),
        }
    target = normalize_rx_drug_name(raw)
    target_stripped = _strip_form_words(target)
    q_doses = dose_tokens_of(raw)
    scored = []
    for i, it in enumerate(items):
        name = _rx_norm_name_of(it)
        name_stripped = _rx_norm_stripped_of(it)
        if name == target:
            score = 0
        elif name_stripped == target_stripped:
            score = 1
        elif name.startswith(target) or name_stripped.startswith(target_stripped):
            score = 2
        elif target in name or target_stripped in name_stripped:
            score = 3
        elif target_stripped and (target_stripped in name or target_stripped in name_stripped):
            score = 4
        else:
            score = 5
        dose_penalty = 0
        if q_doses:
            item_doses = dose_tokens_of(it.get("ITEM_NAME") or "")
            if not all(t in item_doses for t in q_doses):
                dose_penalty = 1
        scored.append((dose_penalty, score, i, it))
    scored.sort(key=lambda x: (x[0], x[1], x[2]))
    return {
        "items": [x[3] for x in scored[:limit]],
        "total_count": res.get("total_count", len(items)),
        "similar_name": bool(res.get("similar_name", False)),
    }


def _rx_search_one(db, query: str, scan_limit: int):
    """한 가지 검색어로 이름 검색(빠른 nameNorm 부분 일치) → 없으면 정규 키(영문↔한글 약자·용량 단위) 대조."""
    if not query:
        return None
    res = _search_drug_by_name_full(db, query, limit=scan_limit)
    if res["total_count"] > 0:
        return res
    res = _search_rx_by_name_canonical(db, query, limit=scan_limit)
    if res["total_count"] > 0:
        return res
    return None


def _search_drug_name_exact(db, raw: str, scan_limit: int = 40):
    """정확(정규화) 일치 단계: 후보 검색어를 순서대로 줄여 가며 첫 매칭을 돌려준다."""
    norm = normalize_rx_drug_name(raw)
    no_space = re.sub(r"\s+", "", raw)
    dose_stripped_norm = strip_rx_dose(norm)
    dose_stripped_raw = strip_rx_dose(raw)
    short_raw = simplify_drug_keyword(raw)
    short_norm = normalize_rx_drug_name(short_raw)
    first_token = re.split(r"\s+", raw)[0] if raw else ""
    before_paren = raw.split("(")[0].strip()

    # 정규화(용량 단위 통일 + 영문 약자→한글 표기)를 먼저 시도해
    #   'PMS리스페리돈정 0.5mg' / 'pms 리스페리돈정 0.5mg' → '피엠에스리스페리돈정0.5밀리그램' 정확 일치를 잡는다.
    queries = [
        norm,
        raw,
        no_space,
        dose_stripped_norm,
        dose_stripped_raw,
        short_norm,
        short_raw,
        first_token,
        before_paren,
    ]
    seen = set()
    for q in queries:
        qq = str(q or "").strip()
        if not qq or qq in seen:
            continue
        seen.add(qq)
        res = _rx_search_one(db, qq, scan_limit)
        if res is not None and res["total_count"] > 0:
            return {"query": qq, "result": res}
    return None


def search_drug_name_by_rules(db, query: str, limit: int = 5, scan_limit: int = 40) -> dict:
    """처방전·약봉투 약품명 1개를 오프라인 DB에서 대조한다 (모바일 앱 searchDrugNameByRules 이식).

    - 입력: db(낱알 DB 목록) · query(처방전에 적힌 약품명) · limit(최대 후보 수)
    - 반환: {"items": [...], "total_count": N, "similar_name": bool}
      · similar_name=True 이면 호출부는 절대 '이름 일치'로 표시하지 않고 '유사 이름 · 확인 필요'(주황)로 표시한다.
    """
    raw = str(query or "").strip()
    if not raw or not db:
        return _empty_name_result()
    exact = _search_drug_name_exact(db, raw, scan_limit=scan_limit)
    if exact is not None:
        return _rerank_rx_candidates(raw, exact["result"], limit)
    return _search_rx_drug_name_fuzzy(db, raw, limit=limit)


def search_drug_name_match(db, query: str, limit: int = 40) -> dict:
    """수동 '약품명 검색' 통합 검색 (모바일 앱 searchDrugNameMatch 이식).

    처방전 [search_drug_name_by_rules] 와 같은 매칭 규칙(영문 약자 ↔ 한글 발음 표기 · 용량 단위 통일 ·
    용량 우선 정렬 · 정확 일치 0건일 때만 유사 이름 1글자 보정)을 쓰면서,
    기존 일반 부분 일치(검색어 그대로 + 제형·용량을 뗀 키워드) 결과도 합집합으로 유지한다.
    · similar_name=True 면 호출부는 절대 '이름 일치'로 표시하지 않고 '유사 이름 · 확인 필요'(주황)로 표시한다.
    """
    raw = str(query or "").strip()
    if not raw or not db:
        return _empty_name_result()
    # 합집합·건수 계산을 정확히 하기 위해 내부 스캔 상한은 DB 전체 크기로 둔다.
    scan_limit = max(40, len(db))
    exact = _search_drug_name_exact(db, raw, scan_limit=scan_limit)
    if exact is None:
        return _search_rx_drug_name_fuzzy(db, raw, limit=limit)
    merged = list(exact["result"]["items"])
    if exact["query"] != raw:
        plain = _search_drug_by_name_full(db, raw, limit=scan_limit)
        if plain["items"]:
            seen = {id(it) for it in merged}
            union = list(merged)
            for it in plain["items"]:
                if id(it) not in seen:
                    seen.add(id(it))
                    union.append(it)
            merged = union
    merged_res = {
        "items": merged,
        "total_count": len(merged),
        "similar_name": bool(exact["result"].get("similar_name", False)),
    }
    return _rerank_rx_candidates(raw, merged_res, limit)


def search_local_drug_by_name_result(drug_query: str, limit: int = 4) -> dict:
    """PILL_DB 기준 약품명 통합 검색 결과(상태값 포함).

    반환: {"items": [...], "total_count": N, "similar_name": bool}
    """
    return search_drug_name_match(PILL_DB, drug_query, limit=limit)


def search_local_drug_by_name(drug_query: str):
    """하위 호환 래퍼 — 약품명 통합 검색 결과의 상위 4건 목록만 돌려준다."""
    return search_local_drug_by_name_result(drug_query, limit=4)["items"]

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
    auto_corrected: bool = False,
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
        if auto_corrected:
            return "amber", "🔍 오인식 자동 보정 일치 1건 · 원본 각인·외형 확인 필요"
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
        _legend = globals().get("CONFUSABLE_LEGEND", "0↔O/1↔I↔L/5↔S/8↔B/2↔Z/H↔N↔M/E↔F/C↔G/U↔V/P↔R")
        sim_txt = f"적용 ({_legend})" if any("유사문자 보정" in n for n in notes) else "미적용"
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
