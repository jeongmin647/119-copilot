# -*- coding: utf-8 -*-
"""119 약물스캔 — 처방전 판독 상태 분류 · '위험 없음' 오표시 차단 안전 가드.

의존: pill_db (약품명 정규화 · 민감정보 마스킹).
"""
import re

import streamlit as st

from pill_db import mask_sensitive_info, simplify_drug_keyword

# ==========================================
# 처방전 판독 상태 코드 단 안전 가드 (v1.4-T-1220)
#   AI가 약물을 못 읽었거나 '판독 불가'인데 '특이 위험 없음'으로 요약해도
#   코드 단에서 차단·대체한다. (프롬프트 수정에만 의존하지 않음)
# ==========================================
RX_UNREADABLE_MESSAGE = "약물을 확인하지 못했습니다. 위험도를 평가할 수 없습니다."
RX_UNREADABLE_ACTION = (
    "처방전을 더 선명하게 다시 촬영하거나, 처방전에 적힌 약품명을 아래 '2. 식약처 다중 약품 조회' "
    "또는 💊 낱알 탭의 약품명 직접 검색에 입력해 확인해 주세요."
)
RX_UNREADABLE_MARKERS = (
    "판독 불가", "판독불가", "읽을 수 없", "읽지 못", "읽지못", "인식 불가", "인식불가",
    "확인 불가", "확인불가", "식별 불가", "식별불가", "판독할 수 없", "알 수 없", "알수없",
    "미판독", "unreadable", "not readable", "cannot read",
)
RX_NO_DRUG_MARKERS = (
    "처방된 약물이 없", "처방된 약품이 없", "식별된 약물이 없", "식별된 약품이 없",
    "약물이 없거나", "약품이 없거나", "약물이 없", "약품이 없", "복용 약물 없",
    "약물 없음", "약품 없음", "해당 약물 없", "해당 약품 없",
)
_RX_RISK_FREE_RE = re.compile(
    r"(?:특이\s*)?(?:위험(?:도|성|요소|요인)?|문제|부작용|소견)\s*(?:가|이|은|는|의)?\s*(?:없음|없다|없습니다|없어요|없)"
    r"|(?:특이\s*)?사항\s*없음"
    r"|이상\s*(?:은|이|가)?\s*없(?:음|다|습니다|어요)?"
    r"|위험하지\s*않(?:음|다|습니다)"
    r"|안전(?:함|하다|합니다)"
)


def _rx_has_unreadable_marker(text: str) -> bool:
    t = str(text or "").lower()
    return any(m.lower() in t for m in RX_UNREADABLE_MARKERS)


def _rx_has_no_drug_claim(text: str) -> bool:
    t = str(text or "").lower()
    return any(m.lower() in t for m in RX_NO_DRUG_MARKERS)


def _is_rx_non_drug_token(token: str) -> bool:
    t = str(token or "").strip().lower()
    if not t:
        return True
    if t in {"없음", "none", "null", "-", "n/a", "해당없음", "해당 없음"}:
        return True
    if _rx_has_unreadable_marker(t) or _rx_has_no_drug_claim(t):
        return True
    if any(k in t for k in ("판독", "읽을 수", "읽지 못", "인식 불가", "확인 불가", "식별 불가")):
        return True
    return False


def parse_rx_drug_line(raw_list_line: str) -> list:
    """[추출약품목록] 한 줄에서 실제 약품명만 추출한다. '판독 불가' 같은 상태 문구는 약품명에서 제외."""
    line = mask_sensitive_info(str(raw_list_line or "")).strip()
    line = re.sub(r"^[-*•]\s*", "", line).strip()
    if not line:
        return []
    drugs = []
    for item_raw in re.split(r"[,，]", line):
        raw = item_raw.strip()
        if _is_rx_non_drug_token(raw):
            continue
        cleaned = simplify_drug_keyword(raw)
        if cleaned and not _is_rx_non_drug_token(cleaned) and cleaned not in drugs:
            drugs.append(cleaned)
    return drugs


def classify_rx_reading(parsed_drugs: list, raw_text: str, raw_list_line: str = "") -> dict:
    """처방전 AI 응답을 코드 단에서 판정한다: unreadable / partial / ok.

    모델이 '특이 위험 없음'을 반환했더라도 이 판정이 우선한다.
    """
    drugs = [
        str(d).strip() for d in (parsed_drugs or [])
        if str(d).strip() and not _is_rx_non_drug_token(str(d))
    ]
    text = str(raw_text or "")
    line_txt = str(raw_list_line or "")
    marker_in_line = _rx_has_unreadable_marker(line_txt) or _rx_has_no_drug_claim(line_txt)
    marker_in_text = _rx_has_unreadable_marker(text) or _rx_has_no_drug_claim(text)
    partial_marker = bool(marker_in_line or marker_in_text or "일부만" in text or "일부" in line_txt)
    if not drugs:
        return {
            "state": "unreadable",
            "label": "⚠️ 판독 불가 · 약물을 확인하지 못했습니다",
            "message": RX_UNREADABLE_MESSAGE,
            "actions": RX_UNREADABLE_ACTION,
            "drugs": [],
            "has_unreadable_marker": bool(marker_in_line or marker_in_text),
        }
    if partial_marker:
        return {
            "state": "partial",
            "label": f"⚠️ 일부만 확인 · 확인된 약품 {len(drugs)}개",
            "message": (
                f"확인된 약품은 {', '.join(drugs)} {len(drugs)}개이며, "
                "판독되지 않았거나 확인 불가인 약품이 더 있을 수 있습니다. 전체 위험도는 평가할 수 없습니다."
            ),
            "actions": (
                "원본 처방전·약봉투와 대조해 누락된 약품이 없는지 확인하고, "
                "확인되지 않은 약품명은 직접 입력·검색해 주세요."
            ),
            "drugs": drugs,
            "has_unreadable_marker": True,
        }
    return {
        "state": "ok",
        "label": f"✅ 약품 {len(drugs)}개 확인",
        "message": "",
        "actions": "",
        "drugs": drugs,
        "has_unreadable_marker": False,
    }


def sanitize_rx_unsafe_claims(text: str, state: str = "partial") -> str:
    """판독 불가/일부 판독 응답에서 '위험 없음'·'안전' 단정 문구를 코드 단에서 차단·대체한다."""
    if not text:
        return text
    if state == "unreadable":
        fixed = "약물을 확인하지 못했습니다. 위험도를 평가할 수 없습니다."
    else:
        fixed = "확인된 약품만 기준이며, 미확인 약품 가능성이 있어 전체 위험도는 평가할 수 없습니다."
    out_lines = []
    for line in str(text).splitlines():
        if "핵심위험요약" in line or "위험요약" in line:
            if state == "unreadable" or _RX_RISK_FREE_RE.search(line):
                sep = "：" if ("：" in line and ":" not in line) else ":"
                head = line.split(":")[0].split("：")[0].strip() or "- 핵심위험요약"
                out_lines.append(f"{head} {sep} {fixed}")
                continue
        out_lines.append(_RX_RISK_FREE_RE.sub(fixed, line))
    return "\n".join(out_lines)


def build_rx_guarded_summary(status_info: dict) -> str:
    """판독 불가/일부 판독 상태에서 AI 요약 대신 화면에 표시할 안전 안내문을 만든다."""
    info = status_info or {}
    state = info.get("state")
    if state == "unreadable":
        return (
            "[처방전 판독 상태]\n"
            f"- {RX_UNREADABLE_MESSAGE}\n"
            f"- 다음 행동 : {RX_UNREADABLE_ACTION}"
        )
    if state == "partial":
        drugs = info.get("drugs") or []
        return (
            "[처방전 판독 상태 — 일부만 확인]\n"
            f"- 확인된 약품 : {', '.join(drugs) if drugs else '없음'}\n"
            f"- {info.get('message') or '판독되지 않았거나 확인 불가인 약품이 더 있을 수 있습니다. 전체 위험도는 평가할 수 없습니다.'}\n"
            f"- 다음 행동 : {info.get('actions') or '원본 처방전과 대조하고 확인되지 않은 약품명은 직접 입력·검색해 주세요.'}"
        )
    return ""


def render_rx_read_status(status_info: dict, has_manual_drugs: bool = False):
    """처방전 판독 상태(판독 불가/일부 판독)를 카드 위에 명확히 표시한다."""
    if not isinstance(status_info, dict):
        return
    state = status_info.get("state")
    if state == "unreadable":
        if has_manual_drugs:
            st.warning(
                "⚠️ AI가 처방전에서 약물을 확인하지 못했습니다. 직접 입력한 약품명으로만 "
                "식약처 DB 조회와 고위험 경고를 표시합니다. 나머지 약품은 원본 처방전으로 확인해 주세요."
            )
        else:
            st.error(
                f"⛔ {status_info.get('message') or RX_UNREADABLE_MESSAGE}\n\n"
                f"**다음 행동:** {status_info.get('actions') or RX_UNREADABLE_ACTION}"
            )
    elif state == "partial":
        st.warning(
            f"⚠️ 일부만 확인되었습니다. {status_info.get('message') or ''}\n\n"
            f"**다음 행동:** {status_info.get('actions') or ''}"
        )


def _rx_similar_drugs(drugs: list, rx_match_map: dict = None) -> list:
    """유사 이름(1글자 오독 보정) 결과만으로 찾은 약품명 목록 — 절대 '이름 일치'로 세지 않는다."""
    if not isinstance(rx_match_map, dict):
        return []
    out = []
    for d in (drugs or []):
        info = rx_match_map.get(d)
        if isinstance(info, dict) and info.get("similar_name"):
            out.append(d)
    return out


def build_rx_ai_read_rows(drugs: list, rx_db_map: dict, status_info: dict = None, rx_match_map: dict = None):
    """📄 처방전: AI가 읽은 약품 목록과 DB 이름 일치 근거 행을 만든다.

    모바일 앱(pill_engine.dart) 규칙 이식 — 영문 약자 변환·용량 우선 대조·1글자 오독 보정(유사 이름)을 반영한다.
    유사 이름 후보는 '이름 일치'가 아니라 '유사 이름 · 확인 필요'로 따로 표시한다.
    """
    drugs = drugs or []
    matched = sum(1 for d in drugs if rx_db_map.get(d))
    similar = _rx_similar_drugs(drugs, rx_match_map)
    exact_matched = matched - len(similar)
    rows = []
    if isinstance(status_info, dict):
        _st = status_info.get("state")
        if _st == "unreadable":
            rows.append(("판독 상태", f"⛔ {RX_UNREADABLE_MESSAGE}"))
        elif _st == "partial":
            rows.append(("판독 상태", "⚠️ 일부만 확인 — 확인된 약품 외 미확인/판독 불가 약품 가능성 있음"))
    if drugs:
        if similar:
            db_line = (
                f"식약처 DB 정확 일치 {exact_matched}/{len(drugs)}개 · "
                f"⚠️ 유사 이름 · 확인 필요 {len(similar)}개 (1글자 오독 보정)"
            )
        else:
            db_line = f"식약처 DB 이름 일치 {matched}/{len(drugs)}개"
    else:
        db_line = "대조할 약품명 없음"
    rows.extend([
        ("읽은 약품", f"{len(drugs)}개 · " + (" · ".join(drugs) if drugs else "없음")),
        ("DB 대조", db_line),
    ])
    if similar:
        rows.append((
            "유사 이름 후보",
            f"⚠️ {' · '.join(similar)} — 1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인",
        ))
    return rows



def calc_rx_confidence(rx_drugs: list, rx_db_map: dict, rx_match_map: dict = None):
    """처방전 탭: 인식된 약품명의 식약처 DB 매칭 커버리지로 확신도 배지 문구를 만든다.

    유사 이름(1글자 오독 보정) 후보만 있는 약품은 '이름 일치'로 표시하지 않고 amber(확인 필요)로 표시한다.
    """
    if not rx_drugs:
        return "red", "⚠️ 불확실 · 약품명이 인식되지 않았습니다"
    unmatched = [d for d in rx_drugs if not rx_db_map.get(d)]
    if unmatched:
        return "red", f"⚠️ 불확실 · DB 미매칭 약품 {len(unmatched)}개 — 약품명 철자를 확인하세요"
    similar = _rx_similar_drugs(rx_drugs, rx_match_map)
    if similar:
        exact_n = len(rx_drugs) - len(similar)
        if exact_n == 0:
            return "amber", f"⚠️ 유사 이름 후보 · 확인 필요 — 1글자 오독 보정 {len(similar)}개 · 실물 각인·포장 확인"
        return "amber", f"⚠️ 유사 이름 후보 {len(similar)}개 · 확인 필요 (정확 일치 {exact_n}개)"
    if len(rx_drugs) == 1 and len(rx_db_map.get(rx_drugs[0], [])) == 1:
        return "green", "✅ 확정에 가까움 · DB 1건 일치"
    return "green", f"✅ 약품 {len(rx_drugs)}개 모두 식약처 DB와 이름 일치"

