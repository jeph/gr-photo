import com.android.build.api.dsl.ApplicationExtension
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Until an APK is built, `flutter run` takes the app's ID from the namespace
// it finds after the text "android {", so that text has to stay here.
configure<ApplicationExtension> {
    namespace = "io.jeph.grphoto"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.jeph.grphoto"
        // Android 12: Nearby-devices Bluetooth permissions without location,
        // WifiNetworkSpecifier, and MediaStore inserts without storage access.
        minSdk = 31
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // `dev` installs beside `prod` (own application ID and name) and logs
    // camera traffic by default. The GitHub APK and Play bundle share an
    // application ID, but only the APK includes src/standalone.
    // BuildConfig carries the version name that Settings shows.
    buildFeatures {
        buildConfig = true
        resValues = true
    }
    flavorDimensions += "variant"
    productFlavors {
        create("dev") {
            dimension = "variant"
            applicationIdSuffix = ".dev"
            resValue("string", "app_name", "GR Photo Dev")
        }
        create("prod") {
            dimension = "variant"
            resValue("string", "app_name", "GR Photo")
        }
        create("standalone") {
            dimension = "variant"
            resValue("string", "app_name", "GR Photo")
        }
    }

    buildTypes {
        release {
            // The debug key, so `flutter run --release` works without a key of
            // one's own. A released APK is signed again with GR Photo's release
            // key, which the build never holds (tool/sign_release_apk.sh).
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        // Kotlin warnings fail the build (AGENTS.md, "Checks").
        allWarningsAsErrors = true
    }
}

flutter {
    source = "../.."
}

dependencies {
    // MapNetwork gives MapLibre its HTTP client. Both libraries come with
    // the maplibre_gl plugin, which does not pass them on to the app, so
    // they are named here to compile against only: keep the versions the
    // ones the plugin's build.gradle has.
    compileOnly("org.maplibre.gl:android-sdk-opengl:13.7.1")
    compileOnly("com.squareup.okhttp3:okhttp:5.4.0")

    // JVM tests only. Android supplies org.json on the device.
    testImplementation("org.testng:testng:7.12.0")
    testImplementation("org.json:json:20261213")
}

tasks.withType<Test>().configureEach {
    if (name.startsWith("testStandalone")) useTestNG()
}

// Every build first runs the workspace's static checks (format, analyzer,
// camera layer boundary) and stops when one fails (AGENTS.md, "Checks").
val flutterSdk: String =
    Properties()
        .apply { rootProject.file("local.properties").inputStream().use { load(it) } }
        .getProperty("flutter.sdk")
val workspaceChecks =
    tasks.register<Exec>("workspaceChecks") {
        val workspace = rootProject.file("../..")
        workingDir = workspace
        commandLine(workspace.resolve("tool/check.sh").path, "--static")
        environment("FLUTTER_ROOT", flutterSdk)
    }
tasks.named("preBuild") { dependsOn(workspaceChecks) }
