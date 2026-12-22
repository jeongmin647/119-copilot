# v2.25 — google_mlkit_text_recognition: 선택 스크립트(중국어·데바나가리·일본어·한국어)는 compileOnly라
# 이 앱에서는 묶지 않는다 (라틴 문자·숫자만 사용). R8 이 누락 클래스로 빌드를 멈추지 않도록 경고만 끈다.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
