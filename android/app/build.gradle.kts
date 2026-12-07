plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.xiaodouzi.fr"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // 启用核心库脱糖，支持Java 8+ API
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.xiaodouzi.fr"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion  // 设置最低SDK版本为21以支持更多功能
        targetSdk = 35  // 显式设置避免 Flutter 默认值过高导致权限问题
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // 支持向量图
        vectorDrawables.useSupportLibrary = true

        // 刻意不配 ndk.abiFilters：fat 构建下它会被 Flutter 插件无视
        // （FlutterPlugin.kt clear 各 buildType 的 abiFilters 再写回三 ABI 默认值），
        // split-per-abi 下 AGP 又报 Conflicting configuration（abiFilters 与
        // splits.abi 互斥）。arm64 收敛完全由 CI 的 --split-per-abi 承担，
        // workflow 里有 arm64-only 守门步骤兜底。别把 abiFilters 加回来。

        // NDK: 节拍器用 Oboe C++ 实时合成音频
        externalNativeBuild {
            cmake {
                arguments("-DANDROID_STL=c++_shared")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildFeatures {
        prefab = true
    }

    // 签名配置
    signingConfigs {
        create("release") {
            storeFile = file("release.keystore")
            storePassword = "android"
            keyAlias = "release"
            keyPassword = "android"
        }
    }

    buildTypes {
        release {
            // 使用固定签名密钥
            signingConfig = signingConfigs.getByName("release")

            // 启用代码压缩和混淆
            isMinifyEnabled = true
            isShrinkResources = true

            // ProGuard规则
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            isDebuggable = true
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
    }

    // 打包选项
    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
            // BouncyCastle 各 jar 携带同名 OSGi 清单，重复会导致 mergeDebugJavaResource 失败。
            excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
            excludes += "META-INF/DEPENDENCIES"
            excludes += "META-INF/LICENSE*"
            excludes += "META-INF/NOTICE*"
        }
    }

    // Java编译选项
    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }
}

flutter {
    source = "../.."
}

allprojects {
    repositories {
        mavenCentral()
        maven { url = uri("https://jitpack.io") }
    }
}

dependencies {
    // 核心库脱糖
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    // 其他必要的AndroidX库
    implementation("androidx.core:core-ktx:1.12.0")
    implementation("androidx.activity:activity:1.8.0")

    // Oboe: 节拍器 C++ 实时音频
    implementation("com.google.oboe:oboe:1.10.0")

    // APPGate HTTPS 解密：本地 CA 与叶子证书签发（PEM 导出在 bcpkix）
    implementation("org.bouncycastle:bcprov-jdk18on:1.78.1")
    implementation("org.bouncycastle:bcpkix-jdk18on:1.78.1")

    // APPGate 协议解析单元测试
    testImplementation("junit:junit:4.13.2")
}
