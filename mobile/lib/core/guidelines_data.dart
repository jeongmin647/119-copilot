// 119 약물스캔 — 현장표준지침 · 5대 고위험 약물군 부록 · 증상별 현장처치 · 정적 상수.
// tmp_119/guidelines_data.py (v2.0)를 Flutter/Dart로 그대로 이식한 파일입니다.
// 외부 패키지 의존성 없음(순수 상수/규칙 테이블).

const String appVersion = 'v2.30.2';
const String appTitle = '119 약물스캔';
const String resultDisclaimer = '참고용 · 최종 확인은 포장·처방전·성분 표기로';

const String webAppUrl = 'https://119-copilot-mb3cbr4uit4dyjhyehgupq.streamlit.app';

const List<String> colorOptions = [
  '하양', '노랑', '주황', '분홍',
  '빨강', '갈색', '연두', '초록',
  '청록', '파랑', '남색', '자주',
  '보라', '회색', '검정', '투명',
];

const List<String> shapeOptions = [
  '원형', '타원형', '반원형', '삼각형',
  '사각형', '마름모', '장방형', '오각형',
  '육각형', '팔각형', '기타',
];

const List<String> formOptions = ['정제', '경질', '연질', '기타'];

// 분할선은 '없음(홈 없음 확인)'과 '모름(확인 불가)'을 구분하고,
// 필터가 아니라 정렬 가점/감점에만 쓴다.
const String lineNone = '없음';
const String lineUnknown = '모름';
const List<String> lineOptions = ['없음', '+형', '-형', '기타', '모름'];

const Set<String> unknownStateLabels = {
  '', '모름', '모름(확인 안 함)', '확인 안 함', '확인안함', '확인불가', '확인 불가',
  '미상', '불확실', '판단불가', 'unknown', 'none', 'null', '-', '미선택',
  '선택 안 함', '선택안함', '전체(미선택)',
};

const Map<String, List<String>> colorSynonymMap = {
  '하양': ['하양', '백색'],
  '노랑': ['노랑', '미황', '담황'],
  '주황': ['주황', '등색'],
  '분홍': ['분홍', '담홍'],
  '빨강': ['빨강', '적색'],
  '갈색': ['갈색', '다갈'],
  '연두': ['연두', '담녹'],
  '초록': ['초록', '녹색'],
  '청록': ['청록'],
  '파랑': ['파랑', '청색'],
  '남색': ['남색', '감청'],
  '자주': ['자주', '자색'],
  '보라': ['보라'],
  '회색': ['회색'],
  '검정': ['검정', '흑색'],
  '투명': ['투명'],
};

class RedflagRule {
  final String id;
  final String severity; // danger | warning | info
  final String title;
  final String warning;
  final String guideline;
  final String sampleImprint;
  final List<String> keywords;
  final List<String> exclude;

  const RedflagRule({
    required this.id,
    required this.severity,
    required this.title,
    required this.warning,
    required this.guideline,
    required this.sampleImprint,
    required this.keywords,
    required this.exclude,
  });
}

// 2023년 개정 119구급대원 현장응급처치 표준지침 기반 고위험 약물군
const List<RedflagRule> redflagRules = [
  RedflagRule(
    id: 'ntg_contra',
    severity: 'danger',
    title: 'NTG(니트로글리세린) 투여 절대 금기 약물',
    warning: '발기부전치료제(PDE5 억제제) · 폐동맥고혈압약 복용 — 흉통 시에도 NTG 설하투여 절대 금기 (치명적 저혈압 유발)',
    guideline: '2023년 개정 현장표준지침 225p(흉통) · 531p(Nitroglycerin) · 21p(체크리스트)',
    sampleImprint: '비아그라정 50mg → 앞 [VGR 50] / 뒤 [PFIZER] · 마름모 · 파랑',
    keywords: [
      '실데나필', '타다라필', '바데나필', '유데나필', '아바나필', '미로데나필',
      '비아그라', '시알리스', '팔팔', '구구', '자이데나', '엠빅스', '레바티오', '애드서카',
      '발기부전', '폐동맥고혈압',
    ],
    exclude: [],
  ),
  RedflagRule(
    id: 'bleeding_risk',
    severity: 'danger',
    title: '출혈 · 지연성 뇌출혈 고위험 (항응고 · 항혈소판제)',
    warning: '항응고 · 항혈소판제 복용 — 경미한 두부외상 · 낙상에도 두개내 출혈 위험 높음 (중증외상 평가기준 해당, 상급병원 이송 고려)',
    guideline: '2023년 개정 현장표준지침 14p · 107p(중증외상 항응고 기준) · 249p(급성 뇌졸중의증)',
    sampleImprint: '플라빅스정 75mg → 앞 [75] / 뒤 [1171] · 원형 · 분홍',
    keywords: [
      '와파린', '쿠마딘', '리바록사반', '자렐토', '아픽사반', '엘리퀴스',
      '에독사반', '릭시아나', '다비가트란', '프라닥사', '클로피도그렐', '플라빅스',
      '아스피린', '아스트릭스', '티카그렐러', '브릴린타', '프라수그렐', '에피언트',
      '실로스타졸', '프레탈', '항응고', '혈액응고저지', '혈전용해',
    ],
    exclude: ['아토르바스타틴', '로수바스타틴', '리피토', '크레스토'],
  ),
  RedflagRule(
    id: 'hypoglycemia',
    severity: 'warning',
    title: '급성 저혈당 쇼크 주의 (인슐린 · 혈당강하제)',
    warning: '혈당강하제 복용 — 의식저하 · 식은땀 · 경련 시 즉시 혈당 측정 (성인 70mg/dL, 소아 60mg/dL 미만 시 의료지도 하 포도당 투여)',
    guideline: '2023년 개정 현장표준지침 259p(급성 저혈당 의증) · 529p(Dextrose) · 17p(체크리스트)',
    sampleImprint: '포시가정 10mg → 앞 [10] / 뒤 [1428] · 마름모 · 노랑',
    keywords: [
      '인슐린', '글리메피리드', '아마릴', '글리클라지드', '디아미크롱',
      '메트포르민', '글루코파지', '시타글립틴', '자누비아', '리나글립틴', '트라젠타',
      '다파글리플로진', '포시가', '엠파글리플로진', '자디앙', '당뇨병용제',
    ],
    exclude: [],
  ),
  RedflagRule(
    id: 'intoxication_sedation',
    severity: 'warning',
    title: '중독 · 의식저하 · 호흡억제 주의 (수면진정 · 진통약물)',
    warning: '수면제 · 항정신병약 · 진통제 계열 — 과다복용(음독) 의심 시 기도개방 · 산소투여, 복용 시각 · 잔여 알약 수 파악 및 약봉투 지참 이송',
    guideline: '2023년 개정 현장표준지침 387p(중독 표준지침) · 269p(행동 이상 및 자살)',
    sampleImprint: '스틸녹스정 10mg → 앞 [SN 10] / 뒤 없음 · 장방형 · 하양 · -형',
    keywords: [
      '졸피뎀', '스틸녹스', '로라제팜', '아티반', '디아제팜', '바리움',
      '알프라졸람', '자낙스', '클로나제팜', '리보트릴', '쿠에티아핀', '쎄로켈',
      '트라마돌', '트리돌', '펜타닐', '옥시코돈', '코데인', '아세트아미노펜', '타이레놀',
      '최면진정제', '정신신경용제',
    ],
    exclude: [],
  ),
  RedflagRule(
    id: 'cardio_hypotension',
    severity: 'info',
    title: '저혈압 · 서맥 · 실신 감별 주의 (혈압약 · 심혈관약)',
    warning: '강압제 · 베타차단제 · 항부정맥제 복용 — 실신 시 약물 유발 서맥 · 저혈압 확인, NTG 투여 전 수축기혈압(90mmHg 이하) · 맥박(50회 미만) 확인 필수',
    guideline: '2023년 개정 현장표준지침 230p(서맥) · 236p(실신) · 225p · 531p(NTG 활력징후 기준)',
    sampleImprint: '노바스크정 5mg → 앞 [AML 5] / 뒤 없음 · 팔각형 · 하양',
    keywords: [
      '암로디핀', '노바스크', '니페디핀', '아달라트', '딜티아젬', '헤르벤', '베라파밀',
      '비소프롤롤', '콩코르', '카르베딜롤', '딜라트렌', '프로프라놀롤', '인데놀',
      '메토프롤롤', '아테놀롤', '테놀민', '로사르탄', '코자', '발사르탄', '디오반',
      '텔미사르탄', '미카르디스', '아미오다론', '코다론', '디곡신', '혈압강하제', '부정맥용제',
    ],
    exclude: [],
  ),
];

class SymptomTreatment {
  final String severity; // danger | warning | info
  final String title;
  final String criteria;
  final List<String> actions;
  final String guideline;
  final List<String> tags;

  const SymptomTreatment({
    required this.severity,
    required this.title,
    required this.criteria,
    required this.actions,
    required this.guideline,
    required this.tags,
  });
}

// 부록 ②: 증상별 현장 기본 처치 가이드
const List<SymptomTreatment> symptomTreatments = [
  SymptomTreatment(
    severity: 'info',
    title: '저혈압 · 쇼크 → 정맥로 확보 및 수액 처치',
    criteria: '수축기혈압 90mmHg 미만 또는 빈맥 · 창백 · 식은땀 등 관류저하 징후',
    actions: [
      '정맥로 확보 후 생리식염수(NS) 등 등장성 수액 투여 (의료지도 기준 준수)',
      '보온 유지 및 앙와위(필요 시 다리 거상) 자세 유지',
      '폐부종 · 심인성 쇼크 의심 시 폐음 청진 후 과다 수액 투여 주의',
    ],
    guideline: '2023년 개정 현장표준지침 쇼크 · 수액요법 기준',
    tags: ['저혈압', '쇼크', '수액', '생리식염수', '정맥로', 'NS'],
  ),
  SymptomTreatment(
    severity: 'info',
    title: '저산소증 · 호흡곤란 → 단계별 산소 투여',
    criteria: 'SpO2 94% 미만, 호흡수 이상, 청색증 또는 호흡곤란 호소',
    actions: [
      '기본 목표 SpO2 94% 이상: 비강캐뉼라(1~6L) → 단순마스크(6~10L) → 비재호흡마스크(10~15L)',
      'COPD 등 만성 호흡기질환자는 과산소증 주의 (목표 SpO2 88~92%)',
      '호흡부전 · 저환기 진행 시 BVM(백밸브마스크) 보조환기 및 기도유지기 적용',
    ],
    guideline: '2023년 개정 현장표준지침 호흡곤란 · 산소투여 기준',
    tags: ['산소', '호흡곤란', '저산소증', 'SpO2', 'COPD', 'BVM'],
  ),
  SymptomTreatment(
    severity: 'danger',
    title: '외상 · 출혈 · 두부손상 → 지혈 및 중증외상 평가',
    criteria: '활동성 출혈, 두부외상, 낙상 또는 항응고 · 항혈소판제 복용 외상 환자',
    actions: [
      '직접압박 → 압박붕대 → 사지 대량출혈 시 지혈대(토니켓) 적용 및 적용 시각 기록',
      '저체온 예방을 위한 보온 유지 및 필요 시 정맥로 확보',
      '항응고 · 항혈소판제 복용자는 경미한 두부외상도 지연성 뇌출혈 고려해 상급병원 이송',
    ],
    guideline: '2023년 개정 현장표준지침 14p · 107p(중증외상 항응고 기준)',
    tags: ['출혈', '지혈', '외상', '두부손상', '토니켓', '항응고'],
  ),
  SymptomTreatment(
    severity: 'warning',
    title: '의식저하 · 저혈당 → 혈당 측정 및 포도당 처치',
    criteria: '원인 불명 의식저하, 식은땀, 어지럼증, 경련 (성인 70 / 소아 60mg/dL 미만)',
    actions: [
      '의식변화 환자 접촉 시 최우선으로 말초 혈당 측정 시행',
      '의식 명료 · 연하 가능 시 경구 당분(사탕 · 주스 · 포도당 겔) 투여',
      '의식 저하 시 경구 투여 금지(흡인 위험), 정맥로 확보 후 의료지도 하 포도당 정주',
    ],
    guideline: '2023년 개정 현장표준지침 259p(급성 저혈당) · 529p(Dextrose)',
    tags: ['저혈당', '의식저하', '혈당', '포도당', '당뇨'],
  ),
  SymptomTreatment(
    severity: 'danger',
    title: '흉통 · 서맥 · 실신 → 심전도 및 활력징후 감시',
    criteria: '가슴 통증, 압박감, 어지럼증, 실신, 맥박 50회 미만 또는 불규칙',
    actions: [
      '안정 자세 유지, 12유도 심전도 신속 확보 및 저산소증 동반 시 산소 투여',
      'NTG 설하투여 전 수축기혈압(90mmHg 초과) · 맥박(50회 이상) · 발기부전약 복용 여부 필수 확인',
      '혈압약 · 베타차단제 복용자의 실신 시 약물 유발 서맥 · 기립성 저혈압 감별',
    ],
    guideline: '2023년 개정 현장표준지침 225p(흉통) · 230p(서맥) · 236p(실신)',
    tags: ['흉통', '서맥', '실신', '심전도', 'NTG', '혈압약'],
  ),
  SymptomTreatment(
    severity: 'warning',
    title: '경련 · 발작 → 기도 보호 및 2차 손상 방지',
    criteria: '전신 강직-간대 발작, 발작 후 의식혼미 상태',
    actions: [
      '사지 강제 억제 및 입안 이물질(손가락 · 거즈 등) 삽입 절대 금지',
      '주변 위험물 제거, 발작 종료 후 분비물 흡인 방지 위해 회복자세(측위) 유지',
      '산소 투여 및 저혈당 · 두부외상 · 약물 중독 동반 여부 확인',
    ],
    guideline: '2023년 개정 현장표준지침 경련 · 발작 처치 기준',
    tags: ['경련', '발작', '기도', '회복자세', '측위'],
  ),
  SymptomTreatment(
    severity: 'danger',
    title: '약물 중독 · 음독 → 기도 유지 및 약물 정보 확보',
    criteria: '수면제 · 진통제 · 농약 등 과다복용 또는 음독 의심',
    actions: [
      '임의 구토 유발 금지 (식도 손상 · 흡인성 폐렴 위험)',
      '기도개방 · 산소투여 및 의식저하 · 호흡억제 진행 여부 지속 감시',
      '복용 시각 · 추정 복용량 파악 및 남은 약봉투 · 처방전 · 용기 지참 이송',
    ],
    guideline: '2023년 개정 현장표준지침 387p(중독) · 269p(행동 이상 및 자살)',
    tags: ['중독', '음독', '과다복용', '기도', '수면제', '약봉투'],
  ),
];

/// v2.28 — 앱 업데이트 이력 (부록 → 사용법 · 안내 하단 카드 · 최신순 · v1.0 ~ v2.30.2 전체 44개 버전)
class AppChangelogEntry {
  final String version;
  final String summary;

  const AppChangelogEntry({required this.version, required this.summary});
}

const List<AppChangelogEntry> appChangelog = [
  AppChangelogEntry(
    version: 'v2.30.2',
    summary:
        '실전 오독 안전장치 보강 — 소량 매칭(1~5건) 시 혼동 글자 보조 후보(예: AC→AG · 디스텍정 등 2건)를 접이식 섹션으로 투명하게 함께 표시 · 각인이 불확실하고 일치 후보가 너무 많으면(100건 이상 + 신뢰도 55% 이하·불확실 메모·1글자 한쪽 각인) 1순위 확정 카드를 숨기고 경고 후 참고 후보 접힘 · 제형 정반대(정제↔캡슐) 후보 하위 배치·제형 불일치 경고 · 다른 단어 중간에 걸린 약한 부분 각인 매칭 경고 · 기기 OCR·메모 괄호 후보(기기 OCR 후보: AC) 보조 검색 · 마크/로고만 읽혔고 반대면이 비어 있으면 뒤집어서 반대면(뒷면) 촬영 안내 배지 · AI 판독 프롬프트에 로고를 숫자로 억지 판독 금지·반쪽/180° 회전·조명 색상 주의 규칙 추가 · 버전 2.30.2',
  ),
  AppChangelogEntry(
    version: 'v2.30.1',
    summary:
        'v2.30 실행 크래시 긴급 복구 — v2.30에서 켠 R8 코드 축소·리소스 축소(isMinifyEnabled·isShrinkResources)를 꺼서 설치 직후 앱이 켜지지 않던 문제 해결 · 안드로이드 네이티브 보안 강화는 그대로 유지(평문 HTTP 기본 차단 · https VIEW queries · 로컬 AI chat_template_kwargs enable_thinking false · 릴리스 전용 서명 키 연동과 고정 디버그 키 폴백 경고) · proguard-rules.pro는 향후 R8 재도전 참고용으로 보관 · 버전 2.30.1',
  ),
  AppChangelogEntry(
    version: 'v2.30',
    summary:
        '안드로이드 네이티브 보안 강화 — 평문 HTTP 기본 차단(network_security_config base-config false · 상위 도메인에 포함된 중복 하위 도메인 정리) · 외부 브라우저 링크 호환(https VIEW queries) · R8 코드 축소·난독화 및 리소스 축소(isMinifyEnabled·isShrinkResources)와 ML Kit·vibration·image_picker·url_launcher·Flutter embedding keep 규칙 정리 · 릴리스 전용 서명 키(key.properties·환경변수) 연동 구조 구축(미설정 시 고정 디버그 키 폴백 경고) · 로컬 AI 서버 추론(thinking) 끄기 기본 적용(chat_template_kwargs enable_thinking false · vLLM/SGLang/Qwen 호환) · 릴리스 서명 키 발급 가이드 문서화',
  ),
  AppChangelogEntry(
    version: 'v2.29.1',
    summary:
        '제미나이 재검사 마이크로 버그 마무리 — 같은 길이 각인 1글자 치환(NVR↔HVR) 유사도 4점 인식 수정 · 스킴 없이 입력한 사설 IP 주소도 http:// 평문 API 키 경고 표시 · 처방전 가림 JPEG 변환 bytesOffset 명시 · 초저용량 mcg(0.25mcg↔0.3mcg) 반올림 충돌 방지(소수 6자리) · 자동 보정·검색 제안 뒤 불필요한 재검색(헛스캔) 제거 및 다중 스캔 1차 판독 재대조 생략 · 로컬 AI max_tokens 4096 · 추론 태그 제거 파싱 · AI 설정 저장 전 서버 주소·모델명 사전 검증',
  ),
  AppChangelogEntry(
    version: 'v2.29',
    summary:
        '제미나이 코드 진단 전수 패치 — 출동 간 확인 완료 오염 차단(약 확인 세션 격리 · 상세 [이 약이 맞아요] 토글 해제) · 각인 후보 2건 이상 초록 확정 금지(과신 차단 · 용량·실물 대조 안내) · 다중 판독 빈 값 덮어쓰기 차단·각인/외형 유사도 정합 · 처방전 가림 미리보기 원본 비율 일치(BoxFit.contain) · 0% 전송 확인창 · 가림 이미지 JPEG 압축 · Gemini API 키 x-goog-api-key 헤더 이전·maxOutputTokens 2048·temperature 제거 · 전처리 실패 원본 전송 차단·리다이렉트 금지 · OCR 임시 사진 자동 정리 · 중계 재시도 45s/30s 완화 · 검색 디바운스 180ms',
  ),
  AppChangelogEntry(
    version: 'v2.28',
    summary:
        '모든 검색창·입력창 평소 테두리 가시성 개선 — 부록 표준지침 검색·낱알 각인(앞면/뒷면)·약품명 검색·다중 스캔·처방전·설정 입력칸에 슬레이트 테두리(#64748B · 1.3px) 적용, 포커스 시 파란 테두리(1.8px) 유지 · 낱알 1정 상단 세그먼트 바(각인·외형 | 약품명)에도 같은 슬레이트 테두리와 선택 탭 파란 강조 적용 · 검색·매칭·보안 기능 변화 없음',
  ),
  AppChangelogEntry(
    version: 'v2.27',
    summary:
        '약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회·처방전과 같은 용량(mg/mcg/g/%) 우선 정렬·유사 이름 1글자 보정(모든 한글 모음 오독·정·용량 누락 포함 · 유사 이름 · 확인 필요 주황 표시)',
  ),
  AppChangelogEntry(
    version: 'v2.26',
    summary:
        '보안성검토 조치(자동 백업 차단·평문 통신 차단·비밀값 마스킹·AI 응답 검증)·처방전 영문 약자↔한글 표기 자동 변환(PMS↔피엠에스)·유사 이름 1글자 오독 보정(유사 이름 · 확인 필요 표시)·용량(mg) 우선 정렬·용량 일치/불일치 표시',
  ),
  AppChangelogEntry(
    version: 'v2.25',
    summary:
        '온디바이스 OCR 교차검증 추가(기기 내 ML Kit 라틴 문자 OCR · 사진은 기기 밖으로 보내지 않음)·AI 판독 각인과 기기 판독이 다르면 주황 경고(기기 판독: NVR / AI 판독: HVR)·arm64-v8a 전용 빌드로 APK 용량 최적화',
  ),
  AppChangelogEntry(
    version: 'v2.24',
    summary:
        '후보 2열 그리드·상태 라벨 3종(후보 선택 전 N건/확인 완료/인식 실패)·촬영 가이드 오버레이·각인 없음 모양·색만 추정 amber·처방전 약봉투 4중 대조(이름·성분명+함량·EDI 코드 인식·바코드 표시·모름 행)·부분점수 소프트 매칭·동점 정렬 보정·화면 문구 다이어트',
  ),
  AppChangelogEntry(
    version: 'v2.23',
    summary:
        'AI 판독 프롬프트 안전 규칙(분할선·두 줄·곡선·회전 자동 판독)·분할선·보조색상 판독 필드 추가·사진 화질 보강(1600px·품질 85·대비·선명도·EXIF 회전) · 저신뢰 시 자동 재판독(최대 3회 다수결) · 혼동 이웃 1탭 칩 상시 표시(6↔9·M↔W 포함) · 오인식 신고 버튼·로컬 기록(사진 미저장)',
  ),
  AppChangelogEntry(
    version: 'v2.22',
    summary: '처방전 탭 사진 바로 아래 실시간 상단 가림 비율 슬라이더·주황 점선 가림막 적용 · 가림 미리보기 확인 후 [가린 사진으로 AI 스캔] 전송',
  ),
  AppChangelogEntry(
    version: 'v2.21',
    summary: 'AI 각인 오인식(H↔N·O↔0 등) DB 0건 시 자동 보정 매칭 및 유사 각인 1탭 칩 확장 · 분할선 문자를 뗀 각인 매칭과 분할선 유무 정렬 순위 반영',
  ),
  AppChangelogEntry(
    version: 'v2.20',
    summary: '다중 스캔 앞면·뒷면 2장 동시 AI 판독(약포지 좌우 대칭 앞·뒤 각인 매칭) · 낱알 1정 뒷면 사진 선택 첨부(2장 판독)',
  ),
  AppChangelogEntry(
    version: 'v2.19',
    summary: '상단 AI 설정 버튼 숨김(로고 10회 터치 시 열림) 및 영구 저장소 덮어쓰기 업데이트 검증',
  ),
  AppChangelogEntry(
    version: 'v2.18',
    summary: '설정·API 키·테마·북마크 저장소를 Android 영구 폴더(path_provider)로 이전해 업데이트 시 데이터 유지',
  ),
  AppChangelogEntry(
    version: 'v2.17',
    summary: '부록 업데이트 이력을 초기 프로토타입(v1.0)부터 v1.4-T, 네이티브 전 버전까지 세분화 수록',
  ),
  AppChangelogEntry(
    version: 'v2.16',
    summary: 'C안 통합 카드 스플래시(2초 고정·페이드 전환), Gmarket Sans 폰트 적용, 하단 DB·버전 표기 분리, 고정 서명 키 적용',
  ),
  AppChangelogEntry(
    version: 'v2.15',
    summary: '공식 일러스트레이터(ㄱㄱㄷ 경기도소방재난본부) 풀 로고 스플래시, 다크/라이트 모드 마지막 설정 영구 저장, 부록 업데이트 이력 신설',
  ),
  AppChangelogEntry(
    version: 'v2.14',
    summary: '무테두리 상용 앱 스타일 UI 리디자인(하단 4탭 바·여백·버튼 강약), AI 대기 단계별 진행 표시, 약 사진 핀치 줌 확대, 최근 본 약 바로가기',
  ),
  AppChangelogEntry(
    version: 'v2.13',
    summary: '앱 실행 시 자동 서버 워밍업(/health), 전송 사진 1024px 압축 최적화, 최초 구동 기존/신규 출동 선택, 최종 화면 뒤로가기 종료 확인창',
  ),
  AppChangelogEntry(
    version: 'v2.12',
    summary: '처방전 상단 큰 박스 제거, 부록 약학정보원 바로가기 외부 브라우저 연결, 중계 서버 502/503 자동 1회 재시도',
  ),
  AppChangelogEntry(
    version: 'v2.11',
    summary: '업로드 사진 미리보기 썸네일, 처방전 도움말 접이식 정리, 부록 사용법·안내 탭 신설, 기본 모델 gemini-3.5-flash-lite 갱신',
  ),
  AppChangelogEntry(
    version: 'v2.10',
    summary: 'AI 카메라·사진첩 스캔(외부 Gemini / 내부망 로컬 AI 교체형) 및 공식 ㄱㄱㄷ 앱 아이콘 적용',
  ),
  AppChangelogEntry(
    version: 'v2.0 ~ v2.9',
    summary: 'Flutter 네이티브 앱 전환, 경기도소방재난본부 로고·벡터 UI, 4탭 좌우 스와이프, 출동 메모 북마크·복구 배너, 고위험(2회)·주의(1회) 실진동, 유사 각인 1탭 보정, 약포지 낱알 총 개수 1줄 스테퍼',
  ),
  AppChangelogEntry(
    version: 'v1.4-T',
    summary: '(웹앱) 다크모드 스위치·칩 그라데이션·부록 고대비·툴팁 가독성 보완 및 1.4-T 웹앱 완성',
  ),
  AppChangelogEntry(
    version: 'v1.4',
    summary: '(웹앱) 6모듈 구조 분리, 판독 불가 시 안전 차단, 단일 각인 과신 배지 수정 및 처방전 2단계 전송 가드',
  ),
  AppChangelogEntry(
    version: 'v1.32',
    summary: '(웹앱) 다중 스캔 가로 2열 개편, 세 탭 공통 AI 판독 결과 카드 통일 및 맨 위로 다크 글래스 버튼 추가',
  ),
  AppChangelogEntry(
    version: 'v1.31',
    summary: '(웹앱) 개발 배경·목적 및 원클릭 샘플 사진 판독 시연 탑재',
  ),
  AppChangelogEntry(
    version: 'v1.3',
    summary: '(웹앱) 4대 기능 선택형 첫 화면 개편 및 접이식 부록 도입',
  ),
  AppChangelogEntry(
    version: 'v1.22',
    summary: '(웹앱) 119 AI 구급 코파일럿에서 119 약물스캔으로 개명, 약품명 즉시 검색·하이라이트·2색 캡슐 추가',
  ),
  AppChangelogEntry(
    version: 'v1.21',
    summary: '(웹앱) 노인 다빈용 약 13,182건 전수 검증(1순위 96.0%, 후보 99.8%) 및 3사 AI 교차 검증',
  ),
  AppChangelogEntry(
    version: 'v1.2',
    summary: '(웹앱) 다중 스캔(약포지) 도입 및 첫 화면 카드형 UI 개편',
  ),
  AppChangelogEntry(
    version: 'v1.12',
    summary: '(웹앱) 처방전·약봉투 상단 개인정보(성명·주민번호) 자동 마스킹 슬라이더 미리보기 도입',
  ),
  AppChangelogEntry(
    version: 'v1.11',
    summary: '(웹앱) 119 표준지침 5대 고위험 약물군 경보 및 증상별 응급처치 부록 수록',
  ),
  AppChangelogEntry(
    version: 'v1.1',
    summary: '(웹앱) 식약처 낱알식별정보 25,551건 내장 DB 탑재 및 오프라인 0.06초 즉시 검색 구현',
  ),
  AppChangelogEntry(
    version: 'v1.07',
    summary: '(제미나이 웹앱) 처방전·약봉투 스캔과 낱알 앞·뒤 각인 식별 2개 탭 분리',
  ),
  AppChangelogEntry(
    version: 'v1.06',
    summary: '(제미나이 웹앱) 식약처 API 버전(03·02·01) 자동 호환 및 약학정보원 통합검색 연결',
  ),
  AppChangelogEntry(
    version: 'v1.05',
    summary: '(제미나이 웹앱) 실시간 스트리밍 출력 및 약품명 꼬리표(서방정·장용정 등) 자동 제거',
  ),
  AppChangelogEntry(
    version: 'v1.04',
    summary: '(제미나이 웹앱) 오인식 시 화면 내 직접 수정·재검색 입력창 추가',
  ),
  AppChangelogEntry(
    version: 'v1.03',
    summary: '(제미나이 웹앱) Gemini 모델 gemini-3.5-flash-lite 전환 및 API 키 연동 완료',
  ),
  AppChangelogEntry(
    version: 'v1.02',
    summary: '(제미나이 웹앱) Streamlit Cloud 배포 경로·설정(TOML) 오류 해결 및 웹앱 첫 구동',
  ),
  AppChangelogEntry(
    version: 'v1.01',
    summary: '(제미나이 웹앱) 식약처 의약품 낱알식별정보 API 전용 코드 전환(각인·약효분류 조회)',
  ),
  AppChangelogEntry(
    version: 'v1.0',
    summary: '(제미나이 웹앱) Gemini 비전 + 식약처 e약은요 API 연동 Streamlit 최초 프로토타입',
  ),
];

String matchGuidelineRuleId(String badgeText) {
  final t = badgeText.toLowerCase();
  if (['230', '236', '서맥', '실신', '혈압약', '저혈압'].any(t.contains)) {
    return 'cardio_hypotension';
  }
  if (['225', '531', '흉통', 'ntg', '21p', '금기'].any(t.contains)) {
    return 'ntg_contra';
  }
  if (['107', '14p', '249', '출혈', '항응고', '항혈소판', '뇌졸중'].any(t.contains)) {
    return 'bleeding_risk';
  }
  if (['259', '529', '저혈당', '17p', 'dextrose', '포도당', '당뇨'].any(t.contains)) {
    return 'hypoglycemia';
  }
  if (['387', '269', '중독', '자살', '음독', '과다복용', '호흡억제'].any(t.contains)) {
    return 'intoxication_sedation';
  }
  return '';
}
