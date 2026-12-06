import java.util.Base64

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseRequested = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}
val dartDefines = (project.findProperty("dart-defines") as String?)
    .orEmpty()
    .split(',')
    .mapNotNull { encoded ->
        runCatching {
            val decoded = String(Base64.getDecoder().decode(encoded), Charsets.UTF_8)
            decoded.substringBefore('=') to decoded.substringAfter('=', "")
        }.getOrNull()
    }
    .toMap()
val requiredReleaseDefines = setOf(
    "UPDATE_ED25519_PUBLIC_KEYS",
    "UPDATE_TRUSTED_CERT_SHA256",
)
val missingReleaseDefines = requiredReleaseDefines.filter {
    dartDefines[it].isNullOrBlank()
}.toSet()
val ed25519PublicKeySetPattern = Regex(
    "^[A-Za-z0-9._-]{1,64}:[A-Za-z0-9+/]{43}=" +
        "(?:;[A-Za-z0-9._-]{1,64}:[A-Za-z0-9+/]{43}=)*$",
)
val certificatePinPattern = Regex("^[0-9a-fA-F]{64}(?:,[0-9a-fA-F]{64})*$")
val invalidReleaseDefines = buildList {
    for (name in listOf("UPDATE_ED25519_PUBLIC_KEYS", "SOURCE_CATALOG_ED25519_PUBLIC_KEYS")) {
        val value = dartDefines[name]
        if (!value.isNullOrBlank() && !ed25519PublicKeySetPattern.matches(value.trim())) {
            add(name)
        }
    }
    val pins = dartDefines["UPDATE_TRUSTED_CERT_SHA256"]
    if (!pins.isNullOrBlank() && !certificatePinPattern.matches(pins)) {
        add("UPDATE_TRUSTED_CERT_SHA256")
    }
}

// Keep Flutter, Chaquopy and CMake on the same architectures. Hard-coding all
// three here made an arm64 Flutter build retain the other Python runtimes.
val flutterPlatformAbis = mapOf(
    "android-arm" to "armeabi-v7a",
    "android-arm64" to "arm64-v8a",
    "android-x64" to "x86_64",
)
val requestedAndroidAbis = (project.findProperty("target-platform") as String?)
    ?.split(',')
    ?.map { platform ->
        flutterPlatformAbis[platform]
            ?: throw GradleException("Unsupported ArcShelf Android platform: $platform")
    }
    ?: flutterPlatformAbis.values.toList()

android {
    namespace = "com.arcshelf.community"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.arcshelf.community"
        manifestPlaceholders["appLabel"] = "ArcShelf 开源版"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters.clear()
            abiFilters.addAll(requestedAndroidAbis)
        }
    }

    val releaseKeystorePath = System.getenv("ARCSHELF_ANDROID_KEYSTORE_PATH")
    val releaseKeyAlias = System.getenv("ARCSHELF_ANDROID_KEY_ALIAS")
    val releaseStorePassword = System.getenv("ARCSHELF_ANDROID_STORE_PASSWORD")
    val releaseKeyPassword = System.getenv("ARCSHELF_ANDROID_KEY_PASSWORD")
    val hasReleaseSigning = listOf(
        releaseKeystorePath,
        releaseKeyAlias,
        releaseStorePassword,
        releaseKeyPassword,
    ).all { !it.isNullOrBlank() }
    val releaseSigning = if (hasReleaseSigning) {
        signingConfigs.create("release") {
            storeFile = file(releaseKeystorePath!!)
            storePassword = releaseStorePassword
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = true
        }
    } else {
        null
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            if (releaseSigning != null) {
                signingConfig = releaseSigning
            } else if (releaseRequested) {
                throw GradleException(
                    "Release signing is not configured. Set ARCSHELF_ANDROID_KEYSTORE_PATH, " +
                        "ARCSHELF_ANDROID_KEY_ALIAS, ARCSHELF_ANDROID_STORE_PASSWORD and " +
                        "ARCSHELF_ANDROID_KEY_PASSWORD.",
                )
            }
            if (releaseRequested && missingReleaseDefines.isNotEmpty()) {
                throw GradleException(
                    "Release security keys are not configured. Missing --dart-define values: " +
                        missingReleaseDefines.sorted().joinToString(", "),
                )
            }
            if (releaseRequested && invalidReleaseDefines.isNotEmpty()) {
                throw GradleException(
                    "Release security values are malformed: " +
                        invalidReleaseDefines.sorted().joinToString(", "),
                )
            }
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

dependencies {
    implementation("org.mozilla:rhino:1.7.15.1")
    implementation("org.jsoup:jsoup:1.24.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(project(":source-plugin-sdk"))
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
}

android.testOptions.unitTests.isIncludeAndroidResources = true
tasks.withType<Test>().configureEach {
    jvmArgs("--add-opens=java.base/jdk.internal.access=ALL-UNNAMED")
}
tasks.configureEach {
    if (name == "packageDebugUnitTestForUnitTest") dependsOn("copyFlutterAssetsDebug")
}
