package org.proverbs31.aura

import com.ryanheise.audioservice.AudioServiceActivity

/**
 * Main (and only) Android activity for Aura.
 *
 * Extends [AudioServiceActivity] instead of the default FlutterActivity so the
 * audio_service plugin can share a single Flutter engine between the UI and the
 * background playback service — required for lock-screen/notification controls.
 */
class MainActivity : AudioServiceActivity()
