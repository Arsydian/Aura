# Audio stack: audio_service, audio_session, and just_audio all live under
# com.ryanheise and register platform-channel callbacks (audio focus /
# interruption listeners among them). R8 in release builds must not strip or
# rename them — a shrunk audio_session silently stops delivering interruption
# events, so playback never pauses/resumes around calls and navigation prompts.
-keep class com.ryanheise.** { *; }

# ExoPlayer / media3 (just_audio's engine).
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**
