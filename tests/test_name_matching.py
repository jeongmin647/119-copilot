# -*- coding: utf-8 -*-
"""119 약물스캔 웹앱 — 약품명 매칭 규칙 단위 테스트 (실제 pills_db.json.gz 기준).

검증 범위 (모바일 앱 pill_engine.dart / ai_db_match.dart 규칙을 파이썬으로 이식한 결과):
  · 영문 약자 ↔ 한글 발음 표기 변환 (pms→피엠에스 · jw→제이더블유 · sk→에스케이 · KT&G→케이티앤지)
  · 용량 단위 통일(mg→밀리그램) · 용량 명시 시 해당 용량 우선 정렬 (피마솔로정 30mg)
  · 한글 초/중/종성 분해 기반 모음 1자 오독 보정 → similar_name=True ('유사 이름 · 확인 필요')
  · 정확 일치 0건일 때만 유사 이름 보정 (짧은 이름·없는 약은 보정하지 않음)
  · 수동 약품명 검색(search_drug_name_match) ↔ 처방전 대조(search_drug_name_by_rules) 결과 일치
  · 유사 이름 결과는 처방전 확신도·근거 행에서도 '이름 일치'로 표시하지 않음 (주황 확인 필요)
"""
import os
import sys

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import pill_db  # noqa: E402
import rx_guard  # noqa: E402

RISP_05 = "피엠에스리스페리돈정0.5밀리그램(리스페리돈)"


@pytest.fixture(scope="module")
def db():
    pill_db.init_pill_db(ROOT)
    assert len(pill_db.PILL_DB) > 20000, "실제 식약처 낱알 DB가 로드되어야 한다"
    return pill_db.PILL_DB


def _names(res):
    return [it["ITEM_NAME"] for it in res["items"]]


# ───────────────────────── 1. 영문 약자 ↔ 한글 발음 표기 ─────────────────────────

def test_en_to_kr_letter_table():
    assert pill_db.normalize_rx_drug_name("PMS리스페리돈정 0.5mg") == "피엠에스리스페리돈정0.5밀리그램"
    assert pill_db.normalize_rx_drug_name("pms 리스페리돈정 0.5mg") == "피엠에스리스페리돈정0.5밀리그램"
    assert pill_db.normalize_rx_drug_name("pms") == "피엠에스"
    assert pill_db.normalize_rx_drug_name("jw") == "제이더블유"
    assert pill_db.normalize_rx_drug_name("sk") == "에스케이"
    assert pill_db.normalize_rx_drug_name("hk") == "에이치케이"
    # KT&G 예외 (A~Z 일괄 변환으로는 안 나오는 표기)
    assert pill_db.normalize_rx_drug_name("KT&G") == "케이티앤지"
    assert pill_db.rx_canonical_name_key("KT&G정10mg") == pill_db.rx_canonical_name_key("케이티앤지정10밀리그램")


def test_canonical_key_equivalence():
    keys = {
        pill_db.rx_canonical_name_key("PMS리스페리돈정 0.5mg"),
        pill_db.rx_canonical_name_key("pms 리스페리돈정 0.5mg"),
        pill_db.rx_canonical_name_key("피엠에스리스페리돈정0.5밀리그램"),
        pill_db.rx_canonical_name_key("피엠에스리스페리돈정0.5밀리그램(리스페리돈)"),
    }
    assert len(keys) == 1
    # 2글자 이상 한글 발음 표기만 역변환 (1글자 '에이' 등은 원문 유지)
    assert pill_db.rx_canonical_name_key("케이티앤지") == "ktg"
    assert pill_db.rx_canonical_name_key("케이티지") == "ktg"
    assert pill_db.rx_canonical_name_key("에스케이") == "sk"
    assert pill_db.rx_canonical_name_key("제이더블유") == "jw"


def test_dose_tokens_and_strip():
    assert pill_db.dose_tokens_of("500mg") == ["500mg"]
    assert pill_db.dose_tokens_of("16/12.5밀리그램") == ["16mg", "12.5mg"]
    assert pill_db.dose_tokens_of("피마솔로정 30mg") == ["30mg"]
    assert pill_db.dose_tokens_of("500밀리그람") == ["500mg"]
    assert pill_db.strip_rx_dose("타이레놀정500밀리그램") == "타이레놀정"
    assert pill_db.strip_rx_dose("타이레놀 500mg") == "타이레놀"
    assert pill_db._strip_form_words("피엠에스리스페리돈정0.5밀리그램") == "피엠에스리스페리돈0.5밀리그램"


def test_search_pms_multi_results(db):
    res = pill_db.search_drug_name_match(db, "pms", limit=40)
    assert res["similar_name"] is False
    assert res["total_count"] == 31
    assert len(res["items"]) == 31
    for nm in _names(res):
        assert "피엠에스" in nm
    rx = pill_db.search_drug_name_by_rules(db, "pms")
    assert rx["total_count"] == 31
    assert rx["similar_name"] is False
    assert res["items"][0]["ITEM_NAME"] == rx["items"][0]["ITEM_NAME"]
    # 하위 호환 래퍼 (기본 4건)
    local = pill_db.search_local_drug_by_name("pms")
    assert len(local) == 4
    assert all("피엠에스" in it["ITEM_NAME"] for it in local)


def test_search_jw_and_sk(db):
    jw = pill_db.search_drug_name_match(db, "jw", limit=40)
    assert jw["similar_name"] is False
    assert jw["total_count"] == 15
    assert all("제이더블유" in nm for nm in _names(jw))

    sk = pill_db.search_drug_name_match(db, "sk", limit=40)
    assert sk["similar_name"] is False
    assert sk["total_count"] == 6
    assert sk["total_count"] >= 5
    sk_names = _names(sk)
    assert all("에스케이" in nm for nm in sk_names[:5])
    assert "에스케이" in sk["items"][0]["ITEM_NAME"]
    # 기존 일반 검색에서 영문 'sk'가 이름 안에 들어 있던 약도 합집합으로 유지 (모바일 앱과 동일)
    assert any("KoruskeradinCap" in nm for nm in sk_names)
    # 처방전 대조(부분 일치)는 정확 5건 — 수동 검색 합집합이 이를 포함한다
    sk_rx = pill_db.search_drug_name_by_rules(db, "sk")
    assert sk_rx["total_count"] == 5
    assert sk_rx["items"][0]["ITEM_NAME"] == sk["items"][0]["ITEM_NAME"]

    # DB에 '에이치케이' 표기 약품 없음 → 양쪽 모두 0건
    hk = pill_db.search_drug_name_match(db, "hk", limit=40)
    assert hk["total_count"] == 0
    assert hk["similar_name"] is False


def test_existing_plain_search_not_broken(db):
    amox = pill_db.search_drug_name_match(db, "amoxicillin", limit=40)
    assert amox["total_count"] > 0 and amox["similar_name"] is False
    assert any("amoxicillin" in nm.lower() for nm in _names(amox))

    vit = pill_db.search_drug_name_match(db, "VITAMIN", limit=40)
    assert vit["total_count"] > 0 and vit["similar_name"] is False

    # 짧은 한글 검색 건수 유지
    jeong = pill_db.search_drug_name_match(db, "정", limit=40)
    assert jeong["total_count"] == 20328
    assert len(jeong["items"]) == 40
    assert jeong["similar_name"] is False
    ta = pill_db.search_drug_name_match(db, "타", limit=40)
    assert ta["total_count"] == 3877


# ───────────────────────── 2. 정확 일치 (용량 단위 통일) ─────────────────────────

def test_pms_risperidone_exact_match(db):
    for q in ["PMS리스페리돈정 0.5mg", "pms 리스페리돈정 0.5mg"]:
        res = pill_db.search_drug_name_match(db, q, limit=40)
        assert res["similar_name"] is False, q
        assert res["total_count"] == 1, q
        assert res["items"][0]["ITEM_NAME"] == RISP_05, q
        rx = pill_db.search_drug_name_by_rules(db, q)
        assert rx["similar_name"] is False, q
        assert rx["total_count"] == 1, q
        assert rx["items"][0]["ITEM_NAME"] == RISP_05, q


# ───────────────────────── 3. 용량 우선 정렬 ─────────────────────────

def test_dose_priority_sort_pimasolo_30mg(db):
    res = pill_db.search_drug_name_match(db, "피마솔로정 30mg", limit=40)
    assert res["similar_name"] is False
    assert res["total_count"] == 2
    names = _names(res)
    assert "피마솔로정30밀리그램" in names[0]
    i30 = next(i for i, n in enumerate(names) if "피마솔로정30밀리그램" in n)
    i60 = next((i for i, n in enumerate(names) if "피마솔로정60밀리그램" in n), -1)
    assert i30 == 0
    if i60 >= 0:
        assert i30 < i60

    # 처방전 대조도 같은 1순위 (용량 명시 시 해당 용량 우선)
    rx = pill_db.search_drug_name_by_rules(db, "피마솔로정 30mg")
    assert "피마솔로정30밀리그램" in rx["items"][0]["ITEM_NAME"]

    # 반대 용량을 명시하면 그 용량이 최상위
    res60 = pill_db.search_drug_name_match(db, "피마솔로정 60mg", limit=40)
    assert "피마솔로정60밀리그램" in res60["items"][0]["ITEM_NAME"]

    # 용량 없는 검색은 기존 일반 검색 순서 유지
    res_plain = pill_db.search_drug_name_match(db, "피마솔로정", limit=40)
    plain = pill_db._search_drug_by_name_full(db, "피마솔로정", limit=40)
    assert _names(res_plain) == _names(plain)
    assert res_plain["total_count"] == plain["total_count"]


def test_pms_05mg_dose_first(db):
    res = pill_db.search_drug_name_match(db, "pms 0.5mg", limit=40)
    assert res["similar_name"] is False
    assert res["total_count"] == 31
    assert res["items"][0]["ITEM_NAME"] == RISP_05
    assert "0.5밀리그램" in res["items"][1]["ITEM_NAME"]


# ───────────────────────── 4. 모음 1자 오독 보정 → 유사 이름 · 확인 필요 ─────────────────────────

@pytest.mark.parametrize("q", [
    "피엠에스리스페라돈정 0.5mg",  # ㅏ ↔ ㅣ
    "PMS리스페라돈정 0.5mg",      # 영문 약자 + ㅏ ↔ ㅣ
    "PMS리스페라돈 0.5mg",        # 제형 '정' 누락 + ㅏ ↔ ㅣ
    "피엠에스리스페러돈정 0.5mg",  # ㅓ ↔ ㅣ
    "피엠에스리스페리단정 0.5mg",  # ㅏ ↔ ㅗ
    "피엠에스리스페리딘정 0.5mg",  # ㅣ ↔ ㅗ
    "피엠에스리스페리동정 0.5mg",  # 종성 1글자 차이 (기존 편집거리 1)
])
def test_vowel_1char_misread_similar_name(db, q):
    res = pill_db.search_drug_name_match(db, q, limit=40)
    assert res["similar_name"] is True, q
    assert res["total_count"] == 1, q
    assert res["items"][0]["ITEM_NAME"] == RISP_05, q
    rx = pill_db.search_drug_name_by_rules(db, q)
    assert rx["similar_name"] is True, q
    assert rx["items"][0]["ITEM_NAME"] == RISP_05, q
    assert res["items"][0]["ITEM_NAME"] == rx["items"][0]["ITEM_NAME"], q


def test_fuzzy_without_dose_returns_all_strengths(db):
    res = pill_db.search_drug_name_match(db, "피엠에스리스페라돈", limit=40)
    assert res["similar_name"] is True
    assert res["total_count"] == 4
    for it in res["items"]:
        assert "피엠에스리스페리돈정" in it["ITEM_NAME"]
    assert RISP_05 in _names(res)


def test_fuzzy_only_when_no_exact_match(db):
    none = pill_db.search_drug_name_match(db, "존재하지않는약품정", limit=40)
    assert none["total_count"] == 0
    assert none["similar_name"] is False
    # 짧은 이름은 유사 보정하지 않고 기존 일반 검색 그대로
    short = pill_db.search_drug_name_match(db, "피마정", limit=40)
    assert short["similar_name"] is False
    assert short["total_count"] == 58


def test_hangul_decomposition_and_tier_unit():
    assert pill_db._hangul_parts_of("라") == (5, 0, 0)   # ㄹ + ㅏ
    assert pill_db._hangul_parts_of("리") == (5, 20, 0)  # ㄹ + ㅣ
    assert pill_db._hangul_parts_of("돈") == (3, 8, 4)   # ㄷ + ㅗ + ㄴ
    # 같은 초성·종성, 혼동 모음 그룹(ㅏ↔ㅣ) → tier 0
    assert pill_db._rx_fuzzy_tier("라", "리") == 0
    assert pill_db._rx_fuzzy_tier("러", "리") == 0
    # 같은 초성·종성, 혼동 그룹 밖 모음(ㅗ↔ㅏ) → tier 1 (기존 편집거리 1)
    assert pill_db._rx_fuzzy_tier("단", "돈") == 1
    # 종성/자음 차이 → tier 1
    assert pill_db._rx_fuzzy_tier("동", "돈") == 1
    # 2자 이상 차이 → 보정 대상 아님
    assert pill_db._rx_fuzzy_tier("리스페라돈", "리스페리딘") == -1
    # 동일 문자열은 정확 일치 단계에서 처리
    assert pill_db._rx_fuzzy_tier("리스페리돈", "리스페리돈") == -1


def test_fuzzy_any_consonant_vowel_only_substitution(db):
    synth = [
        {"ITEM_NAME": "가나다라정10밀리그램(성분)", "_name_norm": "가나다라정10밀리그램(성분)"},
        {"ITEM_NAME": "고두세포정20밀리그램(성분)", "_name_norm": "고두세포정20밀리그램(성분)"},
        {"ITEM_NAME": "하루비타정5밀리그램(성분)", "_name_norm": "하루비타정5밀리그램(성분)"},
    ]
    a = pill_db.search_drug_name_match(synth, "거나다라정 10mg")
    assert a["similar_name"] is True
    assert a["items"][0]["ITEM_NAME"] == "가나다라정10밀리그램(성분)"
    b = pill_db.search_drug_name_match(synth, "구두세포정 20mg")
    assert b["similar_name"] is True
    assert b["items"][0]["ITEM_NAME"] == "고두세포정20밀리그램(성분)"
    c = pill_db.search_drug_name_match(synth, "하러비타정 5mg")
    assert c["similar_name"] is True
    assert c["items"][0]["ITEM_NAME"] == "하루비타정5밀리그램(성분)"
    exact = pill_db.search_drug_name_match(synth, "가나다라정 10mg")
    assert exact["similar_name"] is False
    assert exact["items"][0]["ITEM_NAME"] == "가나다라정10밀리그램(성분)"


# ───────────────────────── 5. 표시 규칙 — 유사 이름은 절대 '이름 일치' 아님 ─────────────────────────

def test_rx_confidence_and_rows_never_call_similar_exact():
    rx_drugs = ["피엠에스리스페라돈정 0.5mg"]
    rx_db_map = {rx_drugs[0]: [{"ITEM_NAME": RISP_05}]}
    rx_match_map = {rx_drugs[0]: {"similar_name": True, "total_count": 1}}

    level, text = rx_guard.calc_rx_confidence(rx_drugs, rx_db_map, rx_match_map)
    assert level == "amber"
    assert "유사 이름" in text and "확인 필요" in text
    assert "이름 일치" not in text

    rows = rx_guard.build_rx_ai_read_rows(rx_drugs, rx_db_map, None, rx_match_map)
    joined = "\n".join(f"{k}: {v}" for k, v in rows)
    assert "유사 이름 · 확인 필요" in joined
    assert "이름 일치" not in joined

    # 정확 일치(영문 약자 변환 포함)는 기존대로 green + '이름 일치'
    rx_db_map2 = {rx_drugs[0]: [{"ITEM_NAME": RISP_05}]}
    rx_match_map2 = {rx_drugs[0]: {"similar_name": False, "total_count": 1}}
    level2, text2 = rx_guard.calc_rx_confidence(rx_drugs, rx_db_map2, rx_match_map2)
    assert level2 == "green"
    assert "이름 일치" in text2 or "1건 일치" in text2

    rows2 = rx_guard.build_rx_ai_read_rows(rx_drugs, rx_db_map2, None, rx_match_map2)
    joined2 = "\n".join(f"{k}: {v}" for k, v in rows2)
    assert "이름 일치" in joined2 and "유사 이름" not in joined2


def test_similar_name_constant_and_local_result_wrapper(db):
    assert pill_db.RX_PATH_NAME == "이름 일치"
    assert pill_db.RX_PATH_SIMILAR_NAME == "유사 이름 · 확인 필요"
    res = pill_db.search_local_drug_by_name_result("피엠에스리스페라돈정 0.5mg")
    assert res["similar_name"] is True
    assert res["items"][0]["ITEM_NAME"] == RISP_05
    # 하위 호환 래퍼도 같은 결과의 상위 4건
    items = pill_db.search_local_drug_by_name("피엠에스리스페라돈정 0.5mg")
    assert items[0]["ITEM_NAME"] == RISP_05
