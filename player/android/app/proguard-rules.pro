# Keep rules for libraries that use reflection and ship no consumer rules
# (youtubedl-android / commons-compress / jackson-databind). Inert while
# isMinifyEnabled = false; consulted if shrinking is ever re-enabled.
#
# Without these, R8 rewriting breaks commons-compress's
# ExtraFieldUtils.<clinit> -> "class AsiExtraField is not a concrete class"
# -> ExceptionInInitializerError -> crash on first YoutubeDL.init().

# On-device yt-dlp engine wrapper (reflection: VideoInfo bean mapping).
-keep class com.yausername.youtubedl_android.** { *; }
-keep class com.yausername.youtubedl_common.** { *; }
-keep class com.yausername.ffmpeg.** { *; }
-keep class com.yausername.aria2c.** { *; }

# commons-compress (zip/slave format discovery via static registries).
-keep class org.apache.commons.compress.** { *; }
-dontwarn org.apache.commons.compress.**

# Jackson databind (bean deserialization is reflective).
-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.fasterxml.jackson.**

# commons-io is used by the engine for extraction; keep its reflective utils.
-keep class org.apache.commons.io.** { *; }
-dontwarn org.apache.commons.io.**

# Kotlin reflection metadata used by jackson-module-kotlin if present.
-keep class kotlin.reflect.jvm.internal.** { *; }
-dontwarn kotlin.reflect.jvm.internal.**
