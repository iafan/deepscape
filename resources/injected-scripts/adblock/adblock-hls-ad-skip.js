// adblock-hls-ad-skip.js — the `ds-hls-skip-ads` scriptlet, Deepscape's own (no uBO counterpart).
//
// Concatenated after adblock-scriptlets.js, whose DS_SCRIPTLETS it adds to, and before
// adblock-scriptlet-runner.js, which runs the rules (see AdBlockUserScripts). Uses the response
// hooks dsRewriteXhrResponses / dsRewriteFetchResponses from adblock-scriptlets.js.

// The ad time ranges of an HLS media playlist, in seconds from its start (where a VOD stream's
// `currentTime` starts), and its total duration; null for a text that isn't one (a master
// playlist lists variants, not segments). A period runs from one #EXT-X-DISCONTINUITY to the
// next, and is an ad when any of its tag lines satisfies `isAdTag`; adjacent ad periods merge.
function dsHlsAdRanges(text, isAdTag) {
    if (!/^\s*#EXTM3U/.test(text) || text.indexOf("#EXTINF:") === -1) return null;
    var lines = text.split(/\r?\n/);
    var t = 0, periodStart = 0, periodIsAd = false, ranges = [];
    function closePeriod() {
        if (!periodIsAd || t <= periodStart) return;
        var last = ranges[ranges.length - 1];
        if (last && periodStart - last.end < 0.01) last.end = t;
        else ranges.push({ start: periodStart, end: t });
    }
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        if (line.charAt(0) !== "#") continue;
        if (line === "#EXT-X-DISCONTINUITY") {
            closePeriod();
            periodStart = t;
            periodIsAd = false;
        } else if (line.slice(0, 8) === "#EXTINF:") {
            var seconds = parseFloat(line.slice(8));
            if (seconds > 0) t += seconds;
        } else if (isAdTag(line)) {
            periodIsAd = true;
        }
    }
    closePeriod();
    return { ranges: ranges, duration: t };
}

function dsFormatSeconds(t) {
    var m = Math.floor(t / 60);
    var s = (t - m * 60).toFixed(1);
    return m + ":" + (s.length < 4 ? "0" : "") + s;
}

// Skip the ads stitched into an HLS stream. A site that hands the stream's URL to a <video>
// leaves WebKit's own player to load the playlists and segments, out of the page's reach,
// so the ads can't be cut from what plays — Prime Video does this. When the page reads the
// media playlist itself (fetch() or XHR, URL matching `urlPattern`), its ad periods — the
// ones with a tag line matching `adTagPattern` — are noted, and a video that plays into one
// is moved to its end. A master playlist starts a new title and clears the noted ranges.
DS_SCRIPTLETS["ds-hls-skip-ads"] = function (adTagPattern, urlPattern) {
    if (!adTagPattern) return;
    var isAdTag = dsMakeMatcher(adTagPattern);
    var urlMatches = dsMakeMatcher(urlPattern || "");
    var ranges = [];
    function wanted(request) { return urlMatches(request.url); }
    function observe(raw, url) {
        if (typeof raw !== "string" || raw.indexOf("#EXTM3U") === -1) return raw;
        if (raw.indexOf("#EXT-X-STREAM-INF") !== -1) {
            if (ranges.length) dsLog("ds-hls-skip-ads: new master playlist, ad ranges cleared");
            ranges = [];
            return raw;
        }
        var parsed = dsHlsAdRanges(raw, isAdTag);
        // An audio or subtitle playlist may carry no ad tags; it mustn't clear the ranges.
        if (!parsed || !parsed.ranges.length) return raw;
        ranges = parsed.ranges.map(function (r) { return { start: r.start, end: r.end, misses: 0 }; });
        var total = ranges.reduce(function (sum, r) { return sum + r.end - r.start; }, 0);
        dsLog("ds-hls-skip-ads:", ranges.length, "ad break(s),", total.toFixed(1) + "s of", dsFormatSeconds(parsed.duration),
            "—", ranges.map(function (r) { return dsFormatSeconds(r.start) + "–" + dsFormatSeconds(r.end); }).join(", "),
            "—", url);
        return raw;
    }
    dsRewriteXhrResponses(wanted, observe);
    dsRewriteFetchResponses(wanted, observe);

    // The break `t` falls in, or null. The last quarter second of a break isn't worth a seek.
    function breakAt(t) {
        for (var i = 0; i < ranges.length; i++) {
            if (t >= ranges[i].start - 0.05 && t < ranges[i].end - 0.25) return ranges[i];
        }
        return null;
    }

    // Move `video` past break `r`. The video is hidden until a frame from the new position is
    // drawn, so the break's frames never show — the ones already decoded included.
    function skip(video, r, reason) {
        // A player that keeps pulling playback back into the break wins after a few tries,
        // rather than the two fighting over it. Tries more than 5 s apart are separate visits to
        // the break (a later seek back into it).
        var now = Date.now();
        if (now - (r.lastSkip || 0) > 5000) r.misses = 0;
        r.lastSkip = now;
        if (r.misses >= 5) { reveal(video); return; }
        r.misses++;
        var target = r.end + 0.05;
        if (isFinite(video.duration) && target > video.duration) target = video.duration;
        dsLog("ds-hls-skip-ads: skipping", dsFormatSeconds(r.start) + "–" + dsFormatSeconds(r.end), "at",
            dsFormatSeconds(video.currentTime), "(" + reason + ", video duration", dsFormatSeconds(video.duration || 0) + ")");
        hide(video);
        try { video.currentTime = target; } catch (e) { dsLog("ds-hls-skip-ads: seek failed", e); reveal(video); }
    }

    var hidden = new WeakMap(); // video → its inline opacity before hiding
    function hide(video) {
        if (hidden.has(video)) return;
        hidden.set(video, video.style.opacity);
        video.style.opacity = "0";
    }
    function reveal(video) {
        if (!hidden.has(video)) return;
        var opacity = hidden.get(video);
        hidden.delete(video);
        video.style.opacity = opacity;
    }
    // Reveal once a frame from outside every break has been drawn.
    function revealAfterFrame(video) {
        if (!hidden.has(video) || breakAt(video.currentTime)) return;
        var done = false;
        function show() { if (done) return; done = true; if (!breakAt(video.currentTime)) reveal(video); }
        if (typeof video.requestVideoFrameCallback === "function") video.requestVideoFrameCallback(show);
        // A paused video draws no new frame, and the callback can be late; never stay hidden.
        setTimeout(show, video.paused ? 0 : 300);
    }

    function check(video, reason) {
        if (!ranges.length) return;
        // While seeking, currentTime is the seek's target: a seek into a break is redirected
        // before any of the break is decoded.
        var r = breakAt(video.currentTime);
        if (r) { skip(video, r, reason); return; }
        if (!video.seeking) revealAfterFrame(video);
        scheduleNext(video);
    }

    // timeupdate fires only every quarter second or so, which would let a break play for
    // that long; a timer for the next break's start skips it on time instead.
    var timers = new WeakMap();
    function scheduleNext(video) {
        clearTimeout(timers.get(video));
        if (video.paused || video.seeking || !(video.playbackRate > 0)) return;
        var t = video.currentTime;
        var next = null;
        for (var i = 0; i < ranges.length; i++) {
            if (ranges[i].start > t && (!next || ranges[i].start < next.start)) next = ranges[i];
        }
        if (!next || next.start - t > 2) return;
        var delay = Math.max(0, (next.start - t) / video.playbackRate * 1000 - 40);
        timers.set(video, setTimeout(function () {
            if (video.paused || video.seeking) return;
            var r = breakAt(Math.max(video.currentTime, next.start));
            if (r === next && video.currentTime >= next.start - 0.1) skip(video, next, "timer");
            else scheduleNext(video);
        }, delay));
    }

    // Media events don't bubble, but a capturing listener on the document still sees them.
    ["loadedmetadata", "play", "playing", "timeupdate", "seeking", "seeked", "ratechange"].forEach(function (type) {
        document.addEventListener(type, function (event) {
            var target = event.target;
            if (target && target.tagName === "VIDEO") check(target, type);
        }, true);
    });
    document.addEventListener("pause", function (event) {
        if (event.target && event.target.tagName === "VIDEO") clearTimeout(timers.get(event.target));
    }, true);
};
