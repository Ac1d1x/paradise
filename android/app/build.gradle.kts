import java.io.FileInputStream
import java.security.MessageDigest
import java.net.URL
import java.util.Properties
import java.util.zip.ZipInputStream

// Release signing material. The keystore and this file are both gitignored, so a
// clone has neither and falls back to the debug signing config below, which
// keeps `flutter run --release` working for a contributor who only wants to try
// the build. CI writes the real thing from repository secrets before building.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val llamaCppRevision = "77ea610b2b9e84cc5b97ba6196b7066d0861f192"
val llamaCppArchiveSha256 = "b4b599d2801a267ea34879b55a533fb5024dc99c2251508161f3a728b2716075"
val llamaCacheRoot = providers.environmentVariable("BASS_LLAMA_CACHE_DIR").orNull?.let(::file)
    ?: if (System.getProperty("os.name").startsWith("Windows")) file("C:/llama-cache")
       else file(System.getProperty("user.home") + "/.cache/bass/llama")
val llamaSourceDir = llamaCacheRoot.resolve("llama.cpp-$llamaCppRevision")
val bundleEmbedModel = providers.gradleProperty("bundleEmbedModel").orNull == "true"
val bundledModel = file("model-assets/models/bge-small-zh-v1.5-q8_0.gguf")

android {
    namespace = "fan.x0.para"
    compileSdk = 37
    // Pinned rather than taken from flutter.ndkVersion. The PTY JNI needs a
    // CMake that knows posix_openpt and that has been true since 22, and an
    // unpinned NDK is how a toolchain bump turns into a build failure on a
    // machine nobody is watching.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications schedules via java.time, which needs desugaring
        // to run on older Android. Without this, :app:checkDebugAarMetadata fails with
        // "Dependency ':flutter_local_notifications' requires core library desugaring".
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "fan.x0.para"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("boolean", "BUNDLE_EMBED_MODEL", bundleEmbedModel.toString())

        // Flutter owns the APK's ABI list, including under --split-per-abi, so
        // this only has to agree with it rather than drive it.
        externalNativeBuild {
            cmake {
                abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86_64")
                arguments += "-DLLAMA_CPP_SOURCE_DIR=${llamaSourceDir.absolutePath.replace('\\', '/')}"
            }
        }
    }

    buildFeatures {
        buildConfig = true
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    if (bundleEmbedModel) {
        require(bundledModel.isFile) { "bundleEmbedModel=true requires $bundledModel" }
        sourceSets.getByName("main").assets.srcDir(file("model-assets"))
        androidResources.noCompress += "gguf"
    }

    packaging {
        jniLibs {
            // Load bearing, not a preference. With the default the .so files
            // stay compressed inside the APK and there is no file on disk to
            // execve, so proot cannot start at all.
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storePassword = keystoreProperties["storePassword"] as String
                // resolved against this module, so storeFile is relative to
                // android/app rather than to wherever key.properties lives
                storeFile = file(keystoreProperties["storeFile"] as String)
            }
            // v2 and v3 are what actually ship. apksigner on a real build
            // reports v2 true, v3 true, v1 false, and that is the correct
            // outcome rather than a setting that failed: JAR signing only exists
            // for Android 6 and below, this app's minSdk is 24, so no device
            // that can install it reads a v1 signature. enableV1Signing is kept
            // so lowering minSdk does not silently ship an unverifiable package,
            // but it is a no-op at 24.
            //
            // v3 is the reason this is worth stating rather than trusting the
            // default: it is what allows a compromised key to be replaced
            // without publishing under a new package id.
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

val fetchLlamaCpp = tasks.register("fetchLlamaCpp") {
    outputs.dir(llamaSourceDir)
    doLast {
        if (!llamaSourceDir.resolve("CMakeLists.txt").isFile) {
            llamaCacheRoot.mkdirs()
            val archive = llamaCacheRoot.resolve("llama-$llamaCppRevision.zip")
            if (!archive.isFile || MessageDigest.getInstance("SHA-256").digest(archive.readBytes())
                    .joinToString("") { "%02x".format(it) } != llamaCppArchiveSha256) {
                URL("https://github.com/ggml-org/llama.cpp/archive/$llamaCppRevision.zip").openStream().use { input ->
                    archive.outputStream().use(input::copyTo)
                }
            }
            val actual = MessageDigest.getInstance("SHA-256").digest(archive.readBytes())
                .joinToString("") { "%02x".format(it) }
            require(actual == llamaCppArchiveSha256) { "llama.cpp archive checksum mismatch: $actual" }
            val temporary = llamaCacheRoot.resolve("llama-extract-$llamaCppRevision")
            temporary.deleteRecursively()
            temporary.mkdirs()
            ZipInputStream(archive.inputStream().buffered()).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    val relative = entry.name.substringAfter('/', "")
                    if (relative.isNotEmpty()) {
                        val target = temporary.resolve(relative).normalize()
                        require(target.toPath().startsWith(temporary.toPath())) { "Invalid llama.cpp archive path" }
                        if (entry.isDirectory) target.mkdirs() else {
                            target.parentFile.mkdirs()
                            target.outputStream().use(zip::copyTo)
                        }
                    }
                    zip.closeEntry()
                }
            }
            require(temporary.resolve("CMakeLists.txt").isFile) { "Invalid llama.cpp archive" }
            llamaSourceDir.deleteRecursively()
            check(temporary.renameTo(llamaSourceDir)) { "Could not install llama.cpp cache" }
        }
    }
}

tasks.matching { it.name == "configureCMakeDebug[arm64-v8a]" || it.name == "configureCMakeRelease[arm64-v8a]" }.configureEach {
    dependsOn(fetchLlamaCpp)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

val requiredWorkspaceLibs = listOf(
    "armeabi-v7a/libproot_exec.so",
    "armeabi-v7a/libproot_loader.so",
    "armeabi-v7a/libtalloc.so",
    "armeabi-v7a/libandroid-shmem.so",
    "armeabi-v7a/libalpine_rootfs.so",
    "arm64-v8a/libproot_exec.so",
    "arm64-v8a/libproot_loader.so",
    "arm64-v8a/libtalloc.so",
    "arm64-v8a/libandroid-shmem.so",
    "arm64-v8a/libalpine_rootfs.so",
    "x86_64/libproot_exec.so",
    "x86_64/libproot_loader.so",
    "x86_64/libtalloc.so",
    "x86_64/libandroid-shmem.so",
    "x86_64/libalpine_rootfs.so",
)

dependencies {
    // XZInputStream for RootfsExtractor. Debian rootfs images are tar.xz and
    // java.util.zip has no xz, so without this a Debian install cannot unpack.
    implementation("org.tukaani:xz:1.10")

    // Required by isCoreLibraryDesugaringEnabled above. 2.1.4 is the version that
    // works with AGP 9.x; the 1.2.2 that flutter_local_notifications pins in its own
    // module is not supported by this Gradle/AGP generation.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

/**
 * Fetches proot, its shared library dependencies, and the pinned Alpine
 * minirootfs into jniLibs.
 *
 * The binaries are gitignored: they are large, they come from a third party
 * pool that rolls its versions, and checking in a binary nobody reviews is how
 * a supply chain problem becomes permanent. The sha256 of every file is in
 * tool/proot_checksums.txt and the script refuses to finish on a mismatch.
 */
val fetchWorkspaceLibs = tasks.register<Exec>("fetchWorkspaceLibs") {
    workingDir = rootProject.projectDir
    // absolute: the repo root is one above the Gradle root, and a relative
    // path would resolve against workingDir, which is how a fresh checkout
    // (CI) died with 127 while a tree that already had the .so files built fine
    commandLine("bash", file("../../tool/fetch_proot.sh").absolutePath)
    onlyIf {
        val pinned = file("../../tool/proot_checksums.txt").readLines()
            .filter { it.isNotBlank() && !it.startsWith("#") }
            .associate { line ->
                val (hash, path) = line.trim().split(Regex("\\s+"), limit = 2)
                path.removePrefix("android/app/src/main/jniLibs/") to hash
            }
        require(pinned.keys == requiredWorkspaceLibs.toSet()) { "Incomplete PRoot checksums" }
        requiredWorkspaceLibs.any { rel ->
            val library = file("src/main/jniLibs/$rel")
            !library.isFile || MessageDigest.getInstance("SHA-256")
                .digest(library.readBytes()).joinToString("") { "%02x".format(it) } != pinned[rel]
        }
    }
    outputs.upToDateWhen { false }
}

tasks.matching { it.name == "preBuild" }.configureEach {
    dependsOn(fetchWorkspaceLibs)
}
