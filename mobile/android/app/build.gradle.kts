import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ── v2.30 릴리즈 서명 키 로딩 ──
// 우선순위: 환경변수(CI GitHub Secrets) → android/key.properties(로컬 전용 · git 제외).
// 네 값(keystore 경로 · keystore 비밀번호 · alias · key 비밀번호)이 모두 있고 파일이 존재할 때만
// release 전용 서명 키를 사용한다. 하나라도 없으면 기존 fixedDebug로 폴백하고 경고를 출력한다.
val releaseKeystoreProperties = Properties()
val releaseKeystorePropertiesFile = rootProject.file("key.properties")
if (releaseKeystorePropertiesFile.exists()) {
    FileInputStream(releaseKeystorePropertiesFile).use { releaseKeystoreProperties.load(it) }
}

fun releaseSecret(envName: String, propertyName: String): String? {
    val fromEnv = System.getenv(envName)?.trim()
    if (!fromEnv.isNullOrEmpty()) return fromEnv
    val fromProperty = releaseKeystoreProperties.getProperty(propertyName)?.trim()
    if (!fromProperty.isNullOrEmpty()) return fromProperty
    return null
}

val releaseStorePath = releaseSecret("RELEASE_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = releaseSecret("RELEASE_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = releaseSecret("RELEASE_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = releaseSecret("RELEASE_KEY_PASSWORD", "keyPassword")
val resolvedReleaseStoreFile: File? = releaseStorePath?.let { path ->
    val direct = File(path)
    when {
        direct.isAbsolute -> direct
        rootProject.file(path).exists() -> rootProject.file(path)
        else -> file(path)
    }
}
val hasReleaseKeystore = !releaseStorePath.isNullOrEmpty() &&
    !releaseStorePassword.isNullOrEmpty() &&
    !releaseKeyAlias.isNullOrEmpty() &&
    !releaseKeyPassword.isNullOrEmpty() &&
    resolvedReleaseStoreFile?.exists() == true

android {
    namespace = "com.jeongmin647.pillscan119"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.jeongmin647.pillscan119"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // v2.25 — arm64-v8a 전용 경량 빌드: Flutter Gradle 플러그인이 apply() 시점에
        // 기본 3개 ABI(arm64-v8a·armeabi-v7a·x86_64)를 abiFilters에 채우므로,
        // 이 android{} 블록에서 비우고 arm64-v8a만 남긴다 (64비트 네이티브 라이브러리만 APK에 포함 → 용량 절감, 기능은 동일).
        ndk {
            abiFilters.clear()
            abiFilters.add("arm64-v8a")
        }
    }

    signingConfigs {
        // 고정 테스트용 서명 키. 언제 다시 빌드해도 항상 같은 서명이 나오도록
        // 공개 저장소에 커밋된 pillscan-debug.keystore를 사용한다.
        // Android 표준 debug keystore와 같은 공개 비밀번호(android)를 쓰는
        // 테스트/현장 배포용 키이며, 플레이스토어 실서명 키가 아니다.
        create("fixedDebug") {
            storeFile = file("pillscan-debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
        // v2.30 — 정민님이 직접 발급·보관하는 릴리즈 전용 서명 키 (GitHub Secrets 또는 key.properties)
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = resolvedReleaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // v2.30.1 긴급 수정 — R8 disabled due to startup crash on device in v2.30
            // v2.30에서 켠 R8 코드 축소·리소스 축소가 실기기 첫 실행 크래시의 원인이 되어
            // v2.29.1까지와 같은 안전한 상태(축소 끔)로 되돌린다.
            // proguard-rules.pro는 향후 R8 재도전 시 참고용으로 그대로 보관한다.
            isMinifyEnabled = false
            isShrinkResources = false
            // v2.30 — 릴리즈 전용 서명 키가 모두 설정되면 그 키를 사용하고,
            // 아직 Secrets/ key.properties 등록 전이면 기존 fixedDebug로 폴백한다
            // (로컬·CI 어느 곳에서 빌드해도 같은 서명으로 만들어져 기존 설치본 위에 덮어쓰기 업데이트가 되게 한다).
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                println("WARNING: RELEASE_KEYSTORE not configured; falling back to debug keystore")
                signingConfigs.getByName("fixedDebug")
            }
            // v2.25 — ML Kit OCR 플러그인의 선택 스크립트 누락 클래스 경고 억제
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
