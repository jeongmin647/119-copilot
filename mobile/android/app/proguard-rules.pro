# 119 약물스캔 — R8 규칙 (v2.30: isMinifyEnabled=true · isShrinkResources=true 활성화 대비)
#
# Flutter Gradle 플러그인이 다음 규칙을 자동으로 추가한다:
#   - flutter_tools/gradle/flutter_proguard_rules.pro (FlutterPlugin 구현 클래스 keep · io.flutter.plugin.** dontwarn)
#   - proguard-android-optimize.txt (androidx.annotation.Keep 유지)
# 이 파일에는 플러그인·ML Kit·Flutter embedding에 대해 추가로 필요한 규칙만 둔다.

# ── google_mlkit_text_recognition ───────────────────────────────────────────
# 선택 스크립트(중국어·데바나가리·일본어·한국어)는 compileOnly라 이 앱에는 묶지 않는다
# (라틴 문자·숫자만 사용). R8이 누락 클래스로 빌드를 멈추지 않도록 경고만 끈다.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
# ML Kit 텍스트 인식은 내부 구현을 리플렉션/서비스 로더로 찾는다.
# R8이 인식기 구현 클래스를 축소·제거하면 런타임에 인식기가 초기화되지 않는다.
-keep class com.google.mlkit.vision.text.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-dontwarn com.google.mlkit.**

# ── Flutter embedding · 플러그인 등록 ───────────────────────────────────────
# 이 앱은 원격 모듈(지연 컴포넌트)을 쓰지 않아 Play Core 라이브러리를 묶지 않는다.
# FlutterPlayStoreSplitApplication · PlayStoreDeferredComponentManager가 참조하는
# 선택 클래스(com.google.android.play.core.*)가 없다는 경고로 R8 빌드가 멈추지 않게 한다.
-dontwarn com.google.android.play.core.**

# GeneratedPluginRegistrant가 플러그인 클래스를 직접 생성(new)하므로 클래스 이름을 유지한다.
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# ── Flutter 플러그인 (vibration · image_picker · url_launcher) ───────────────
# 각 플러그인의 MethodChannel 핸들러·ActivityResult 콜백·FileProvider 진입점을 유지한다.
-keep class com.benjaminabel.vibration.** { *; }
-keep class io.flutter.plugins.imagepicker.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }
-keep class io.flutter.plugins.flutter_plugin_android_lifecycle.** { *; }
# jni / jni_flutter (플러그인 등록 목록에 포함)
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

# AndroidX FileProvider(이미지 선택·공유 파일 URI)는 name 기반으로 조회된다.
-keep class androidx.core.content.FileProvider { *; }
