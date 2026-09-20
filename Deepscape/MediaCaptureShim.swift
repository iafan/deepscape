//
//  MediaCaptureShim.swift
//  Deepscape
//

import WebKit

/// An opt-in `getUserMedia` shim that reports the browser-side audio DSP knobs
/// (echo cancellation, noise suppression, auto gain) as unavailable and forces them
/// off on every audio capture request.
///
/// Why it exists: WebKit routes an audio track that keeps `echoCancellation` on to
/// macOS's VoiceProcessingIO unit (`CoreAudioCaptureUnit`: `m_shouldUseVPIO =
/// enableEchoCancellation()`). That unit's 48 kHz voice-processing aggregate
/// renegotiates the shared output stream format the instant a call joins; on a
/// Bluetooth headset whose A2DP AAC encoder macOS has pinned to 44.1 kHz (not in the
/// 48 kHz AAC allowlist), the encoder glitches across that boundary — an audible buzz
/// on Google Meet join that only a headset reconnect clears. With `echoCancellation`
/// false WebKit falls to the plain `kAudioUnitSubType_HALOutput` path and stays at the
/// device's native rate, so no renegotiation and no buzz. This mirrors Chromium, which
/// runs its own software AEC and never engages VPIO.
///
/// Gated behind the `downgradeAudioCapabilities` debug setting (off by default), added
/// to a tab's user scripts only when the setting is on (see `WebView.addAllScripts`).
/// It is a deliberate capability downgrade — the page loses browser-provided echo
/// cancellation / noise suppression (Meet supplies its own in software) — offered as a
/// last resort for users hitting the Bluetooth buzz.
enum MediaCaptureShim {
    static let userScript = WKUserScript(
        source: """
            (function() {
                if (!navigator.mediaDevices) return;
                var md = navigator.mediaDevices;

                // Announce the downgrade once per page, the first time the page queries or
                // requests media — a breadcrumb in the session log (the console logger forwards it)
                // confirming the shim was active for a given call.
                var announced = false;
                function announce() {
                    if (announced) return;
                    announced = true;
                    console.log('Deepscape: downgradeAudioCapabilities is on — ' +
                        'echo cancellation / noise suppression reported unavailable and forced off');
                }

                // Merge the three DSP constraints to false onto an audio constraints value,
                // whether it's `true`, an object, or carries `advanced` overrides that
                // re-request them. Explicitly setting false is what matters: the spec
                // defaults echoCancellation to true, so merely hiding it is not enough.
                function forceOff(audio) {
                    if (audio === true || audio == null) audio = {};
                    else audio = Object.assign({}, audio);
                    audio.echoCancellation = false;
                    audio.noiseSuppression = false;
                    audio.autoGainControl = false;
                    if (Array.isArray(audio.advanced)) {
                        audio.advanced = audio.advanced.map(function(a) {
                            a = Object.assign({}, a);
                            delete a.echoCancellation;
                            delete a.noiseSuppression;
                            delete a.autoGainControl;
                            return a;
                        });
                    }
                    return audio;
                }

                function strip(constraints) {
                    if (!constraints || !constraints.audio) return constraints;
                    return Object.assign({}, constraints, { audio: forceOff(constraints.audio) });
                }

                if (md.getUserMedia) {
                    var origGUM = md.getUserMedia.bind(md);
                    md.getUserMedia = function(constraints) { announce(); return origGUM(strip(constraints)); };
                }

                // Advertise the DSP knobs as unsupported so feature-detecting pages don't
                // request them (the forced-false above is the real guarantee).
                if (md.getSupportedConstraints) {
                    var origSupported = md.getSupportedConstraints.bind(md);
                    md.getSupportedConstraints = function() {
                        announce();
                        var s = origSupported();
                        delete s.echoCancellation;
                        delete s.noiseSuppression;
                        delete s.autoGainControl;
                        return s;
                    };
                }

                // A page (Meet) may flip echo cancellation on a live track after capture.
                if (window.MediaStreamTrack && MediaStreamTrack.prototype.applyConstraints) {
                    var origApply = MediaStreamTrack.prototype.applyConstraints;
                    MediaStreamTrack.prototype.applyConstraints = function(constraints) {
                        if (this.kind === 'audio') { announce(); constraints = forceOff(constraints); }
                        return origApply.call(this, constraints);
                    };
                }

                // Legacy callback-style API.
                var legacy = navigator.getUserMedia || navigator.webkitGetUserMedia;
                if (legacy) {
                    var boundLegacy = legacy.bind(navigator);
                    navigator.getUserMedia = function(constraints, success, error) {
                        announce();
                        return boundLegacy(strip(constraints), success, error);
                    };
                }
            })();
            """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )
}
