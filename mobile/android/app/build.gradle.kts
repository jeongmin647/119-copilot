plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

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
    }

    buildTypes {
        release {
            // 로컬·CI 어느 곳에서 빌드해도 같은 서명으로 만들어져
            // 기존 설치본 위에 덮어쓰기 업데이트가 되게 한다.
            signingConfig = signingConfigs.getByName("fixedDebug")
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
