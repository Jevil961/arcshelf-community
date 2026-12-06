plugins { id("com.android.library") }
android {
    namespace = "com.arcshelf.plugin.sdk"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    testOptions { unitTests.isIncludeAndroidResources = true }
}
dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
}
tasks.withType<Test>().configureEach {
    // Robolectric's Android 36 shared-memory shadow needs this JDK 21 test-only access.
    jvmArgs("--add-opens=java.base/jdk.internal.access=ALL-UNNAMED")
}
