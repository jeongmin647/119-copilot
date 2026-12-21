119 약물스캔 — Flutter 네이티브 앱 2단계 v2.13
(최초 구동 기존 출동/신규 출동 선택(직전 북마크 있을 때만 · 신규 출동 시 복구 배너 유지) · 최종 화면 뒤로가기 앱 종료 확인('앱을 종료할까요?' 취소/종료) · 앱 실행 시 백그라운드 서버 자동 워밍업(warmUpServer — localOpenAi {root}/health GET · 35초 타임아웃 · 조용히 무시) · 촬영/선택 사진 전송 최적화(maxWidth/maxHeight 1024 · imageQuality 78) · 처방전 탭 상단 히어로 박스 제거 유지 · 부록 약학정보원 바로가기(url_launcher) 유지 · Render 중계 서버 502/503/504·HTML 자동 1회 재시도+친절 안내 유지 · 사진 미리보기 썸네일(처방전은 가림 적용 이미지) · 기본 Gemini 모델 gemini-3.5-flash-lite · 처방전 탭 UI 정리(웹앱 카드 삭제 · 접이식 도움말) · 부록 4번째 세그먼트 '사용법 · 안내' · v2.10 하이브리드 AI: 외부망 Gemini API / 내부망 OpenAI 호환 로컬 AI 서버 · 카메라 촬영 + 사진첩 선택(image_picker) · 낱알 1정 AI 자동입력 · AI 여러 알 스캔(분석 중 스피너) · 처방전 AI 약품명 대조 · 주의(warning) 1회 진동 · 새 앱 아이콘 · 1단계 오프라인 코어 유지 · 이모지 없는 벡터 UI · 다크모드)

■ 이번(v2.13)에서 바뀐 점

1) 앱 실행 시 백그라운드 자동 서버 워밍업 — lib/core/ai_vision_client.dart · lib/screens/app_shell.dart · lib/widgets/ai_settings_sheet.dart
  · AiVisionClient에 warmUpServer(AiSettings settings) 메서드를 추가했습니다.
  · 조건: 내부망/중계(AiProvider.localOpenAi) 모드이고 로컬 서버 주소(localUrl)가 비어 있지 않을 때만 실행합니다.
  · 동작: 주소 끝의 /chat/completions · /v1 · / 를 정리한 루트({root}) 뒤에 /health 를 붙여 GET 요청을 보냅니다(타임아웃 35초).
    예) https://xxxx.onrender.com/v1/chat/completions → https://xxxx.onrender.com/health
        http://192.168.0.10:11434/v1 → http://192.168.0.10:11434/health
  · 어떤 예외·오류(타임아웃 · 네트워크 없음 · 오프라인 · 502/503 등)가 나도 throw하지 않고 UI에 에러를 띄우지 않으며 조용히 삼킵니다.
  · AppShell 초기화(initState) 시 AiSettingsStore.load() 결과로 warmUpServer를 unawaited로 1회 실행하고,
    AI 설정 시트에서 저장을 완료할 때도 warmUpServer를 1회 호출합니다.
  · 기존 테스트의 httpSender 주입 구조와 호환됩니다(워밍업 GET은 같은 전송 계층을 빈 본문으로 재사용 · httpGetSender 별도 주입도 가능).

2) 촬영/선택 사진 전송 최적화 — lib/core/ai_vision_client.dart
  · image_picker 의 pickImage(...) 옵션을 maxWidth 1600 → 1024 · maxHeight 1600 → 1024 · imageQuality 85 → 78 로 조정해
    각인·처방전 가독성은 유지하면서 모바일 업로드 용량과 전송 시간을 줄였습니다. (scanImageMaxEdge 1024 · scanImageQuality 78 상수)

3) 최종 화면 뒤로가기 시 앱 종료 확인 안내창 — lib/main.dart · lib/screens/home_screen.dart · lib/screens/app_shell.dart
  · AppShell(탭 화면)에서 안드로이드 시스템 뒤로가기를 누르면 먼저 HomeScreen으로 돌아갑니다(AppRoot의 PopScope).
  · 더 이상 뒤로 갈 화면이 없는 HomeScreen(제일 마지막 화면)에서 시스템 뒤로가기를 누르면(PopScope canPop: false)
    '앱을 종료할까요?' 확인 다이얼로그(Key('exit-confirm-dialog') · [취소] / [종료])를 띄웁니다.
  · [종료]를 누르면 SystemNavigator.pop()으로 종료, [취소]를 누르면 창만 닫고 홈 화면을 유지합니다. (연타 시 중복 다이얼로그 방지 플래그 포함)

4) 앱 최초 구동 시 신규 출동 / 기존 출동 선택 + 복구 배너 유지 — lib/core/bookmark_store.dart · lib/main.dart · lib/screens/home_screen.dart · lib/widgets/bookmark_sheet.dart
  · 앱 최초 구동 시 저장된 직전 출동 북마크가 1건 이상 있을 때만 한 번 선택 창(Key('launch-bookmark-dialog') · barrierDismissible: false)을 띄웁니다.
    - 제목: '이전 출동 메모가 있습니다' · 안내: '직전 출동 약물 N건이 남아 있습니다.'
    - [기존 출동](launch-existing-dispatch) → 직전 북마크를 그대로 현재 북마크로 복원·유지하고 시작합니다(복구 배너 불필요 · restoreRecovery()).
    - [신규 출동](launch-new-dispatch) → 현재 북마크는 빈 상태로 시작하되, 이전처럼 '이전 출동 북마크 N건이 있습니다' + [불러오기] / [삭제]
      복구 배너를 그대로 유지해 실수로 신규 출동을 눌러도 언제든 복구할 수 있습니다(startNewDispatch() · 백업 파일 유지).
  · 직전 북마크가 0건이면 선택 창을 띄우지 않고 바로 시작합니다. 선택 창은 이번 실행에서 한 번만 표시합니다.

5) 버전 표기 v2.13 (APP 상단 바 · 스플래시) · main.dart 헤더 주석 · README v2.13 갱신 · 새 패키지 추가 없음 · 테스트 125개 전부 통과

■ v2.12에서 바뀐 점 (v2.13에서도 유지)

1) 처방전 탭 상단 큰 파란 히어로 박스 제거 — lib/screens/scan_tab.dart
  · ScreenHeader 바로 아래를 가리던 '처방전 · 약봉투 AI 판독' 큰 파란 그라데이션 박스(_RxPreviewCard · 'AI 스캔' 배지 · 큰 사각형 아이콘)를
    완전히 삭제했습니다. 이제 ScreenHeader 바로 아래에 'AI 처방전 판독' 스캔 카드([카메라 찍기] · [사진첩] · [AI 설정])부터 시작해
    낱알 1정 · 다중 스캔 탭과 화면 구성이 통일됩니다.
  · 가림 비율 슬라이더(rx-mask-card) · 개인정보 안내(rx-privacy-notice) · 접이식 도움말(rx-help-toggle) · AI 결과 카드는 그대로 유지합니다.

2) 부록 '약학정보원 바로가기' 버튼 — lib/screens/guideline_tab.dart · pubspec.yaml(url_launcher)
  · '식별 불가 약물 & 약학정보원 안내' 카드의 '약학정보원 주소 복사' 버튼을, 누르면 약학정보원
    (https://www.health.kr/searchIdentity/search.asp)을 외부 브라우저로 열어 주는 '약학정보원 바로가기' 버튼(Key('guide-healthkr-open'))으로 교체했습니다.
    (url_launcher 패키지 · launchUrl(Uri, mode: LaunchMode.externalApplication) · Icons.open_in_new_rounded)
  · 브라우저를 열지 못하면 주소를 복사해 붙여넣으라는 스낵바를 띄웁니다. 주소 표시 상자(guide-healthkr-url)는 그대로 유지합니다.
  · pubspec.yaml dependencies: 에 url_launcher: ^6.3.1 을 추가하세요 (터미널에서 flutter pub add url_launcher 한 줄로도 추가할 수 있습니다).

3) Render 중계 서버 502/503/504 · HTML 응답 대응 — lib/core/ai_vision_client.dart
  · 서버가 502 / 503 / 504 상태 코드를 반환하거나 <!DOCTYPE html> (프록시 · Render 안내 페이지) 본문을 반환하면
    로컬/중계 서버 모드(내부망 · OpenAI 호환 주소)에서는 첫 502/503 응답 시 약 3초 대기 후 자동으로 1회 재시도합니다.
  · 재시도 후에도 실패하거나 504 · HTML 응답이면, 원시 HTML(<!DOCTYPE html>...)을 화면에 그대로 뿌리지 않고
    "중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 502/503). 10초 뒤 다시 시도해 주세요." 라는 깔끔한 한국어 안내를 보여 줍니다.
    (504는 "(HTTP 504)"로 표시 · Gemini(외부망) 모드의 502/503/504도 원시 HTML 없이 깔끔한 안내로 바꿉니다)

4) 버전 표기 v2.12 (APP 상단 바 · 스플래시) · main.dart 헤더 주석 · README v2.12 갱신 · 테스트 111개 전부 통과

■ v2.11에서 바뀐 점 (v2.13에서도 유지)

1) 업로드/촬영한 사진 미리보기 썸네일 — lib/widgets/ai_scan_card.dart · screens/search_tab.dart · multi_scan_tab.dart · scan_tab.dart
  · AiScanCard에 previewBytes · previewLabel 을 추가해, 사진 선택/촬영 직후(분석 중 + 분석 완료 후)
    카드 안에 둥근 가로 카드형 썸네일(Image.memory · BoxFit.cover · 96×76 · Key('ai-scan-preview-image'))을 표시합니다.
  · 낱알 1정 · 다중 스캔: 촬영·선택한 사진을 AI로 전송하는 바이트 그대로 미리보기로 보여 줍니다.
  · 처방전: 개인정보 상단 가림(maskTopPortion)이 적용된 실제 전송 이미지를 미리보기로 보여 주어,
    가림이 제대로 됐는지 눈으로 직접 확인할 수 있습니다. (예: 'AI로 전송한 사진 · 위쪽 20% 가림' / 가림 0%면 '가림 없음')
  · 낱알 1정 [초기화] 버튼을 누르면 미리보기·AI 결과·오류가 함께 깔끔히 초기화되고,
    새 사진을 선택하면 미리보기가 새 이미지로 갱신됩니다. (새 사진 분석 중 · 실패 시 옛 미리보기 제거)

2) 기본 Gemini 모델 gemini-3.5-flash-lite — lib/core/ai_settings_store.dart · ai_vision_client.dart · widgets/ai_settings_sheet.dart
  · 모델명 기본값을 gemini-2.5-flash → gemini-3.5-flash-lite 로 변경했습니다. (설정 시트에서 수정 가능)
  · 기존 저장된 설정 파일(pillscan_ai_settings.json)이 있으면 덮어쓰지 않으며 저장된 모델명을 그대로 씁니다.
    (파일이 없거나 모델명이 비어 있을 때만 새 기본값 gemini-3.5-flash-lite 사용 · load()는 파일을 다시 쓰지 않음)

3) 처방전 탭 UI 정리 — lib/screens/scan_tab.dart
  · '웹앱에서도 사용할 수 있어요' 카드와 웹앱 주소 복사 안내를 완전히 삭제했습니다.
  · 하단 '이렇게 동작해요' + '개인정보 가림 미리보기' 영역은 기본 접힘(_showHelp = false) 상태의
    (?) 원형 물음표 토글(Icons.help_outline_rounded · '동작 방식 · 개인정보 가림 미리보기' · Key('rx-help-toggle'))로 바꿔
    누르면 부드럽게 펼쳐지고(AnimatedSize 220ms) 다시 누르면 접힙니다.
  · '개인정보 상단 가림 비율' 슬라이더(Key('rx-mask-card') · Key('rx-mask-percent')) · 개인정보 안내(Key('rx-privacy-notice')) ·
    AI 스캔 카드 · 결과 카드는 그대로 유지합니다.

4) 부록 4번째 세그먼트 '사용법 · 안내' — lib/screens/guideline_tab.dart
  · 기존 3개 세그먼트(전체 · 5대 고위험 · 증상별 처치) 끝에 '사용법 · 안내'(Key('guideline-seg-guide'))를 추가했습니다.
  · 카드 1 · 현장 빠른 사용법(Key('guide-quick-start')) — 각인·모양 검색 & 2단계 AI 사진 스캔 요령(빛 반사 피하기 · 뒷면 각인 없으면 '없음'),
    유사문자 1탭 보정(0↔O · 1↔I↔L · 8↔B · 5↔S · 2↔Z), 진동 경고 구분(고위험 2회 강진동 / 주의 1회 짧은 진동 / 참고 무음),
    출동 메모 북마크 & 직전 출동 복구 배너, 처방전 상단 개인정보 자동 마스킹(비율 슬라이더 조절).
  · 카드 2 · 식별 불가 약물 & 약학정보원 안내(Key('guide-unidentifiable')) — 시럽·연고·점안액·흡입제·파스 등 각인 없는
    외용·액상약은 낱알 스캔으로 식별 불가 안내 · 약학정보원 주소(https://www.health.kr/searchIdentity/search.asp) 표시 및 복사 버튼.
  · 카드 3 · 개인정보 · 오프라인 DB · 면책 고지(Key('guide-privacy-notice')) — 개인정보·촬영 사진 미저장, 식약처 의약품 낱알식별정보 25,551건 내장 DB,
    119 구급 현장 참고 보조도구 고지.
  · '사용법 · 안내' 세그먼트에서는 키워드 검색창을 숨깁니다. 이모지 0개 · Material Icons 사용.

5) 버전 표기 v2.11 (APP 상단 바 · 스플래시) · main.dart 헤더 주석 · README v2.11 갱신 · 테스트 103개 전부 통과

■ v2.10(2단계)에서 바뀐 점 (v2.13에서도 유지)


1) 주의(warning) 진동 1회 추가 — lib/screens/pill_detail_sheet.dart
  · 상세 시트를 열 때 위험도에 따라 진동이 달라집니다 (vibration 패키지 · hasVibrator() 확인 후 호출 · try/catch 안전).
    - danger(고위험) 규칙이 있으면: 기존대로 Vibration.vibrate(pattern: [0, 180, 90, 220])
      → 180ms 진동 → 90ms 쉼 → 220ms 진동 (2회)
    - danger는 없고 warning(주의) 규칙만 있으면: Vibration.vibrate(duration: 140)
      → 140ms 짧은 진동 1회 (반복 패턴 없음)
    - info(참고)만 있거나 경고 규칙이 없으면: 진동을 호출하지 않습니다.
  · danger와 warning이 함께 있는 약은 danger 패턴이 우선합니다.
  · 시험: 타이레놀(주의) 상세 → 140ms 1회 · 노바스크(참고) 상세 → 진동 없음 · danger+warning 혼합 → 패턴 우선.

2) 하이브리드 AI 비전 클라이언트 & 설정
   (lib/core/ai_vision_client.dart · lib/core/ai_settings_store.dart · lib/widgets/ai_settings_sheet.dart · lib/core/ai_db_match.dart)
  · 추가 HTTP 패키지 없이 dart:io HttpClient + dart:convert 만으로 가볍게 동작합니다.
  · 두 가지 모드를 모두 지원합니다.
    - 모드 1(기본) · 외부망 · Gemini API 직접 호출
        POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={apiKey}
        모델명 기본값 gemini-3.5-flash-lite (설정에서 수정 가능 · 예: gemini-2.5-pro) · API 키 입력
    - 모드 2 · 내부망 · OpenAI 호환 로컬 AI 서버
        사용자 입력 URL (예: http://192.168.0.10:11434/v1/chat/completions 또는 사내 vLLM/FastAPI 주소)
        모델명 자유 입력 (예: qwen2.5-vl, llama3.2-vision) · 선택적 Bearer API 키 (비워도 됨)
        (끝이 /v1 이거나 경로가 비어 있으면 /chat/completions 를 자동으로 붙여 줍니다)
  · 설정 저장: 시스템 임시 폴더의 pillscan_ai_settings.json 파일에 try/catch 로 안전하게 저장 →
    앱을 다시 실행해도 유지됩니다. (파일이 없거나 깨져 있어도 기본 설정으로 안전하게 시작)
  · APP 상단 바 우측(다크모드 버튼 바로 옆)에 톱니바퀴 아이콘(Icons.settings_outlined · Key('ai-settings-button'))을
    추가해 언제든 AI 설정 시트를 열 수 있습니다. 각 탭의 AI 스캔 카드 오른쪽 [AI 설정] 링크로도 열립니다.
    - 설정 시트: 모드 선택(외부망 · Gemini / 내부망 · 로컬 AI) · Gemini API 키·모델명 · 로컬 서버 주소·모델명·Bearer 키(선택)
      · 저장된 설정 요약 · 개인정보·보안 안내 · [저장]/[닫기]
  · AI 프롬프트는 반드시 JSON 으로 응답하도록 지시하고, 마크다운 코드블록(```json)이나 앞뒤 설명 문장이 섞여 와도 안전하게 파싱합니다.
    - 낱알 1정(single_pill): front_imprint · back_imprint · shape · color · form · confidence · note
    - 다중 스캔(multi_pill): pills 배열 (각 알약: name · front_imprint · back_imprint · shape · color · form · confidence · note)
    - 처방전(rx): drug_names 배열 (환자 이름·주민번호 등 개인정보는 출력하지 말라고 지시)
  · AI는 "읽기"만 맡고, 최종 후보 매칭은 오프라인 식약처 DB 25,551건이 처리합니다.
    AI가 돌려준 모양·색상·제형은 앱 선택지(원형/타원형…, 하양/노랑…, 정제/경질/연질/기타, 백색→하양·타원→타원형·필름코팅정→정제 등)로
    보정한 뒤 대조하고, 외형이 맞지 않으면 외형을 빼고 각인만으로 다시 찾습니다.
  · 오류(네트워크·시간 초과·키 오류)나 설정 미비 시 카드 안에 친절한 안내 배너가 뜨고,
    설정 문제면 [설정 열기] 버튼으로 바로 설정 시트를 엽니다.

3) 카메라 촬영 + 사진첩 선택 연동 (image_picker: ^1.1.2) — lib/screens/search_tab.dart · multi_scan_tab.dart · scan_tab.dart
  · 낱알 1정: '각인 · 외형 검색' 상단의 AI 사진 스캔 카드를 실제 동작 카드로 업그레이드했습니다.
    - [카메라 찍기] · [사진첩] 버튼 + [AI 설정] 링크 + 현재 AI 설정 요약 1줄 (예: AI: 외부망 · Gemini API · gemini-3.5-flash-lite · 키 설정됨)
    - 사진 선택 → AI 호출 중 로딩 표시 → 성공 시 AI가 읽은 앞면 각인 · 뒷면 각인 · 모양 · 주색상 · 제형을
      아래 검색 입력칸/칩에 자동으로 채우고 즉시 오프라인 25,551건 DB 검색을 실행해 결과를 보여 줍니다.
    - 사진에서 각인을 읽지 못하면 안내 배너만 띄우고 자동 검색은 하지 않습니다. 기존 수동 검색은 100% 그대로 동작합니다.
  · 다중 스캔: PHASE 2 준비 카드를 실제 동작 'AI 여러 알 스캔' 카드([카메라 찍기] · [사진첩] · [AI 설정])로 교체했습니다.
    - v9의 단일 1줄 「약포지의 낱알 총 개수 [-] 4정 [+]」 카드는 그대로 맨 위에 있습니다.
    - AI 사진 분석 중에는 「약포지의 낱알 총 개수」 오른쪽 isAnalyzing 회색 스피너가 실제로 회전합니다.
    - 완료되면 AI가 읽은 약품명/각인 목록을 오프라인 DB에서 대조해 결과 카드로 표시하고(약품별 AI 판독값 · 1순위 결과 카드 ·
      고위험/주의 경고 배너), AI 인식 개수를 낱알 총 개수 스테퍼에 반영합니다(1~20정 범위).
  · 처방전 · 약봉투: [카메라 찍기] · [사진첩] 버튼을 연결했습니다.
    - 고른 사진은 위쪽 가림 비율(기본 20%, 슬라이더 0~40%)만큼 검게 가린 이미지만 만들어 AI로 보냅니다.
      (dart:ui 이미지 코덱·Canvas만 사용 · 추가 패키지 없음 · 가림 처리에 실패하면 사진을 보내지 않고 안내)
    - AI가 읽은 약품명 목록을 오프라인 DB 25,551건과 일괄 대조해 고위험/주의 경고 배너와 약품별 결과 카드를 표시합니다.
      (용량 표기 차이 500mg ↔ 500밀리그램 ↔ 500밀리그람 · 공백 · 제형 접미사가 달라도 가장 비슷한 제품을 찾습니다)
    - 환자 이름 · 주민번호 · 주소 등 개인정보는 저장하지 않고 판독에만 사용하며, 촬영한 사진도 앱에 저장하지 않음을 화면에 안내합니다.

4) 앱 아이콘 적용 (2안 · 아래쪽 빛나는 'ㄱㄱㄷ' 배치)
  · assets/icon.png — 1024×1024 풀블리드 정사각형 원본 (앱 아이콘 마스터)
  · android/app/src/main/res/mipmap-mdpi/ic_launcher.png (48×48)
  · android/app/src/main/res/mipmap-hdpi/ic_launcher.png (72×72)
  · android/app/src/main/res/mipmap-xhdpi/ic_launcher.png (96×96)
  · android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png (144×144)
  · android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png (192×192)
  · 이 zip의 android/app/src/main/res/mipmap-*/ic_launcher.png 를 my_first_app 폴더에 그대로 덮어쓰면
    안드로이드 런처 아이콘이 새 아이콘으로 자동 적용됩니다. (새로 빌드한 APK를 설치하면 적용 · 기존 앱이 남아 있으면 삭제 후 재설치 권장)

5) 버전 표기 v2.11 (APP 상단 바 · 스플래시) · main.dart 헤더 주석 · README v2.11 갱신

■ 1단계(v9) 기능 중 그대로 유지되는 부분
- 다중 스캔 상단 「약포지의 낱알 총 개수」 단일 1줄 스테퍼 — 왼쪽 라벨 · 오른쪽 [-] {count}정 [+] · 기본 4정 · 1~20정
  · 1정에서 [-] 비활성, 20정에서 [+] 비활성 · BookmarkStore(별 북마크)와 완전히 분리된 독립 상태(_pillTotal)
  · isAnalyzing(2단계 AI 사진 판독 중 · 기본값 false)일 때만 개수 오른쪽 15×15 회색 스피너 표시
  · v8의 목표 칩 3 / 4 / 5 / 6+ 와 '확인 X / Y' 상태 박스 · 초록 완료 강조는 없음
- 검색 예시 읽기 전용 (ExampleChip · 눌러도 아무 동작 없음)
  · 낱알 1정 약품명 검색 예시 5개: 타이레놀 · 플라빅스 · 노바스크 · 비아그라 · 아스피린
  · 다중 스캔 약품명 검색 예시 3개: 타이레놀 · 플라빅스 · 노바스크
- 출동 세션 약물 북마크: 카드·상세 시트의 원형 별 버튼 · 우측 아래 별 FAB(건수 배지) · 북마크한 약물 시트 · 전체 비우기
  · 북마크는 메모리 저장(재구동 시 0건) · 직전 세션 복구 배너(systemTemp/pillscan_last_bookmarks.json)
- 유사 각인 1탭 보정 칩(0↔O · 1↔I↔L · 5↔S · 8↔B · 2↔Z) · v2.0 안전 확신도 배지 · 고위험 배지 · 약 이미지 썸네일
- 낱알 1정 2칸 세그먼트(왼쪽 각인 · 외형 검색 | 오른쪽 약품명 검색 · 기본은 각인 · 외형 검색)
- v3 UI: 이모지 0개 벡터 아이콘 · 4탭 좌우 슬라이드(PageView + 입력 유지) · HOME 4카드 선택 · 경기도소방재난본부 로고/심볼 ·
  라이트/다크 모드 · 처방전 가림 슬라이더 미리보기 · 부록 표준지침 검색 + 증상별 현장처치

■ 들어 있는 파일
README.txt
assets/pills_db.json.gz        식약처 낱알 DB 25,551건 (오프라인 내장)
assets/gg_fire_logo_full.png   경기도소방재난본부 풀 로고
assets/gg_fire_symbol.png      ㄱㄱㄷ 심볼 (공식 .ai 벡터에서 투명 PNG로 추출)
assets/icon.png                앱 아이콘 원본 (1024×1024 · 2안 아래쪽 빛나는 ㄱㄱㄷ)
android/app/src/main/res/mipmap-mdpi/ic_launcher.png     48×48
android/app/src/main/res/mipmap-hdpi/ic_launcher.png     72×72
android/app/src/main/res/mipmap-xhdpi/ic_launcher.png    96×96
android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png   144×144
android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png  192×192
lib/main.dart                  앱 시작 · AiScope/BookmarkScope 공급 · 스플래시/오류 화면 · HOME↔APP · 최초 구동 기존/신규 출동 선택 · 다크모드 · v2.13
lib/core/app_theme.dart        라이트/다크 팔레트(AppPalette) · Material 3 테마
lib/core/app_nav.dart          4탭 정의 + 탭별 벡터 아이콘
lib/core/guidelines_data.dart  2023 표준지침 5대 고위험 약물군 · 증상별 현장처치 상수 · appVersion v2.13
lib/core/pill_engine.dart      오프라인 검색 · 유사문자 보정 · 1탭 유사 각인 제안 · 확신도 판정
lib/core/pill_repository.dart  assets/pills_db.json.gz 로더 (Isolate)
lib/core/bookmark_store.dart   출동 세션 북마크 저장소(메모리) · 직전 세션 백업/복구 · startNewDispatch(신규 출동 시 복구 배너 유지) · BookmarkScope
lib/core/ai_settings_store.dart AI 설정 값(모드 · Gemini 키/모델 · 로컬 주소/모델/키) · pillscan_ai_settings.json 저장·불러오기
lib/core/ai_vision_client.dart 하이브리드 AI 클라이언트(dart:io HttpClient) · JSON 파싱 · 사진 선택기(image_picker · 1024px · 품질 78) · AiScope · 502/503/504·HTML 자동 1회 재시도+친절 안내 · 백그라운드 서버 워밍업(warmUpServer · {root}/health GET · 35초)
lib/core/ai_db_match.dart      AI가 읽은 각인·외형·약품명을 오프라인 DB와 대조 (동의어 보정 · 재랭킹 · 위험도 정렬)
lib/screens/home_screen.dart   첫 화면(HOME) — 로고 · 4개 선택 카드 · 뒤로가기 앱 종료 확인창('앱을 종료할까요?' PopScope canPop: false · SystemNavigator.pop)
lib/screens/app_shell.dart     APP 셸 — 상단 바(심볼 · 다크 토글 · AI 설정 톱니바퀴 · 처음으로) · 4탭 스와이프 · 복구 배너 · 북마크 FAB · 초기화 시 서버 자동 워밍업(warmUpServer)
lib/screens/search_tab.dart    낱알 1정 — AI 사진 스캔 카드([카메라 찍기] · [사진첩] · [AI 설정]) → 자동입력 · 즉시 DB 검색 · 2칸 세그먼트
lib/screens/multi_scan_tab.dart 다중 스캔 — 1줄 낱알 총 개수 스테퍼 · AI 여러 알 스캔 카드 · 분석 중 스피너 · DB 대조 결과 카드 · 약품명 즉시 검색
lib/screens/scan_tab.dart      처방전 · 약봉투 — 상단 히어로 박스 없이 ScreenHeader 바로 아래 AI 처방전 판독(위쪽 가림 후 전송 · 미리보기 썸네일 · 약품명 DB 일괄 대조 · 고위험/주의 경고) · 가림 슬라이더 · 접이식 도움말(rx-help-toggle)
lib/screens/guideline_tab.dart 부록 · 표준지침 — 키워드 검색 · 접이식 카드 · 4번째 세그먼트 '사용법 · 안내'(사용법 · 식별 불가 약물/약학정보원 바로가기(url_launcher, guide-healthkr-open) · 개인정보/오프라인 DB/면책 고지)
lib/screens/pill_detail_sheet.dart 결과 카드 · 상세 시트 · 위험도별 진동(danger 패턴 2회 / warning 140ms 1회 / info·없음 미호출)
lib/widgets/common.dart        공통 위젯(카드 · 경고 배너/배지 · 썸네일 · PillShapeIcon · ColorSwatchDot · ExampleChip 등)
lib/widgets/ai_scan_card.dart  AI 사진 스캔 카드 공용 위젯([카메라 찍기] · [사진첩] · [AI 설정] · 사진 미리보기 썸네일(previewBytes · ai-scan-preview-image) · 로딩 · 오류 배너 · 결과 요약)
lib/widgets/ai_settings_sheet.dart AI 설정 시트(외부망 Gemini ↔ 내부망 로컬 AI · 저장 · 저장 완료 시 서버 워밍업 1회)
lib/widgets/bookmark_button.dart 카드 · 상세 시트 공용 원형 별(북마크) 버튼
lib/widgets/bookmark_sheet.dart  북마크 FAB(건수 배지) · 북마크한 약물 시트 · 직전 세션 복구 배너 · 최초 구동 기존 출동/신규 출동 선택 다이얼로그(showLaunchBookmarkChoiceDialog)
lib/widgets/dark_mode_switch.dart 홈 화면 다크모드 스위치
test/pill_engine_test.dart     엔진 단위 테스트 11개
test/app_flow_test.dart        화면 흐름 위젯 테스트 10개 (이모지 0 · 스와이프 · 벡터 칩 · 처방전 AI 카드 · 접이식 도움말 · 부록 '사용법 · 안내' 4번째 세그먼트 · 약학정보원 바로가기 url_launcher 호출 검증 포함)
test/bookmark_test.dart        북마크 · 복구 배너 · v2.13 최초 구동 기존/신규 출동 선택 · 뒤로가기 종료 확인창 · 위험도별 진동(v2.10: danger 패턴 2회 / warning 140ms 1회 / info·규칙없음 미호출 · danger 우선 · hasVibrator false · 채널 예외) · 320×568 · 이모지 0 스캔
test/imprint_suggestion_test.dart 유사 각인 제안 단위 4 · 1탭 보정 위젯 2 · 320×568 포함
test/multi_scan_counter_test.dart v9 단일 1줄 스테퍼 · 스피너 · 읽기 전용 예시 · 320×568 테스트
test/search_tab_segments_test.dart 2칸 세그먼트 · v2.10 AI 사진 스캔 카드(버튼 3개 · 설정 요약) · 320×568 라이트/다크
test/ai_vision_test.dart       v2.13 2단계 AI 테스트 55개 (AI 설정 저장소 · 기본 모델 gemini-3.5-flash-lite · 기존 파일 미덮어쓰기 · JSON 파싱 · Gemini/로컬 요청 조립 · DB 대조 · 설정 시트 · 낱알 자동입력 · 다중 스캔 스피너 · 처방전 대조 · 가림 처리 · 사진 미리보기 썸네일 표시/갱신/초기화 · 처방전 가림 이미지 미리보기 · 접이식 도움말 · 320×568 · 처방전 히어로 박스 제거 · 중계 서버 502/503/504·HTML 자동 1회 재시도+친절 안내 · 앱 실행 자동 워밍업/health GET · Gemini 모드·빈 URL 미호출 · 실패 조용히 삼킴 · 설정 저장 시 워밍업 · 사진 전송 최적화 1024px·품질 78)

■ 적용 방법 (my_first_app 폴더)
1. 이 zip을 my_first_app 폴더에서 압축 해제 → README.txt, lib/, assets/,
   android/app/src/main/res/mipmap-*/ic_launcher.png 가 덮어써집니다.
   (이 zip에는 pubspec.yaml · android/ 의 나머지 파일은 들어 있지 않습니다 — my_first_app의 것을 그대로 쓰고, 아래 2~4번만 손으로 반영하세요.)

2. my_first_app/pubspec.yaml 의 dependencies: 아래에 의존성 3줄을 추가하세요 (v8에서 vibration, v2.10에서 image_picker, v2.12에서 url_launcher 추가 · v2.13은 새 패키지 없음):
   dependencies:
     flutter:
       sdk: flutter
     vibration: ^3.0.0
     image_picker: ^1.1.2
     url_launcher: ^6.3.1

   (cupertino_icons 등 기존 항목은 그대로 두고 이 세 줄만 추가하면 됩니다.
    터미널에서 flutter pub add url_launcher 를 실행해도 같은 줄이 추가됩니다.)

3. my_first_app/pubspec.yaml 의 flutter: 아래에 assets 3줄이 들어 있는지 확인하세요 (v5부터 동일, 변경 없음 · assets/icon.png 는 런처 아이콘용 원본이라 assets 목록에 넣지 않아도 됩니다):
   flutter:
     uses-material-design: true
     assets:
       - assets/pills_db.json.gz
       - assets/gg_fire_logo_full.png
       - assets/gg_fire_symbol.png

4. my_first_app/android/app/src/main/AndroidManifest.xml 의 <manifest ...> 태그 안에 아래 권한 2줄이 들어 있는지 확인하고,
   없으면 추가하세요:
     <uses-permission android:name="android.permission.VIBRATE"/>
     <uses-permission android:name="android.permission.CAMERA"/>
   · VIBRATE — 고위험(danger) · 주의(warning) 약 실제 진동
   · CAMERA — image_picker 카메라 촬영 (첫 촬영 시 시스템이 카메라 권한을 요청합니다. 사진첩 선택은 Android 13+ 별도 저장소 권한이 필요 없습니다)

5. (선택) my_first_app/test/widget_test.dart (flutter create 기본 템플릿)가 남아 있으면
   예전 MyApp()을 참조해 테스트만 실패할 수 있으니 지우거나 그대로 두고 앱 빌드만 하셔도 됩니다.

6. 실행 중인 앱을 완전히 정지한 뒤 터미널에서:
     flutter pub get
     flutter build apk --release
   (v2.10에서 pubspec.yaml 에 image_picker: ^1.1.2 를, v2.12에서 url_launcher: ^6.3.1 을 추가했습니다 — 아직 안 하셨다면 flutter pub get 을 꼭 한 번 실행하세요.)

7. 앱 아이콘이 바로 바뀌지 않으면 기존 앱을 삭제한 뒤 새 APK를 설치하세요. (런처가 예전 아이콘을 캐시하는 경우가 있습니다)

■ 참고
- 검색 · 표준지침 · 다중 스캔 약품명 검색 · 약포지의 낱알 총 개수 수동 카운터 · 북마크 · 위험도별 진동은 100% 오프라인으로 동작합니다.
- AI 사진 판독(낱알 1정 · 다중 스캔 · 처방전)은 [AI 설정]에서 입력한 곳으로만 사진을 보냅니다.
  · 외부망(기본): Gemini API 키를 입력하면 바로 사용할 수 있습니다. 모델명 기본값은 gemini-3.5-flash-lite 이며 수정할 수 있습니다.
  · 내부망: 사내 vLLM · FastAPI · Ollama 등 OpenAI 호환(/v1/chat/completions) 서버 주소와 모델명을 입력하세요. 외부 인터넷 없이 사내 서버로만 사진이 전송됩니다.
  · AI 설정을 하지 않아도 수동 검색 · 표준지침 · 북마크는 그대로 사용할 수 있습니다.
- 처방전 · 약봉투 사진은 환자 정보가 있는 위쪽을 가림 비율(기본 20%)만큼 검게 가린 뒤에만 전송합니다. 환자 이름·주민번호 등 개인정보는 저장하지 않으며 사진도 앱에 저장하지 않습니다.
- 위험도별 진동: 고위험(danger · NTG 금기 · 출혈/항응고 위험)은 패턴 2회 [0,180,90,220], 주의(warning · 저혈당 · 중독/진정)는 140ms 1회, 참고(info · 혈압약)는 진동 없음.
- 약 이미지 썸네일 사진(식약처 낱알 사진)은 인터넷이 될 때만 표시되고, 오프라인이면 알약 아이콘으로 대체됩니다.
- 결과는 참고용입니다. 최종 확인은 의약품 포장 · 처방전 · 성분 표기로 하세요.
