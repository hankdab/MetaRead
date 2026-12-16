plugins {
    id("com.android.application")
}

android {
    namespace = "com.cyberzen.yuanyue"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.cyberzen.yuanyue"
        minSdk = 23
        targetSdk = 35
        versionCode = 2
        versionName = "0.2.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
