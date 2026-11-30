(function startTranscriptCopy(token) {
    "use strict";

    const slot = "__raycastYouTubeTranscript";
    const expanded = "ENGAGEMENT_PANEL_VISIBILITY_EXPANDED";
    const modernRow = "transcript-segment-view-model";
    const legacyRow = "ytd-transcript-segment-renderer";
    const duration = 55_000;
    const deadline = performance.now() + duration;
    const scrollTolerance = 1;
    let renderedWatch;

    function videoIdFromURL() {
        const url = new URL(location.href);
        if (url.protocol !== "https:" || !["www.youtube.com", "youtube.com"].includes(url.host)) return null;
        return url.pathname === "/watch" ? url.searchParams.get("v") : null;
    }

    const videoId = videoIdFromURL();
    if (!videoId) return "unsupported";
    if (window[slot]?.pending()) return "busy";

    class TranscriptError extends Error {}

    function verifyVideo(watch) {
        if (videoIdFromURL() !== videoId ||
            (watch && (!watch.isConnected || watch.getAttribute("video-id") !== videoId))) {
            throw new TranscriptError("page-changed");
        }
    }

    async function waitFor(read, timeout, watch) {
        const until = Math.min(deadline, performance.now() + timeout);
        do {
            verifyVideo(watch);
            const value = read();
            if (value) return value;
            await new Promise(resolve => setTimeout(resolve, 60));
        } while (performance.now() < until);
        verifyVideo(watch);
        return null;
    }

    function rowsIn(panel) {
        const rows = panel.querySelectorAll(modernRow);
        return rows.length ? rows : panel.querySelectorAll(legacyRow);
    }

    function openPanel(watch) {
        return Array.from(watch.querySelectorAll("ytd-engagement-panel-section-list-renderer")).find(panel => {
            if (panel.getAttribute("visibility") !== expanded) return false;
            const target = panel.getAttribute("target-id") ?? panel.querySelector("[data-target-id]")?.getAttribute("data-target-id");
            return /transcript/i.test(target ?? "") || rowsIn(panel).length > 0;
        });
    }

    function panelLoading(panel) {
        const list = panel.querySelector("ytd-transcript-segment-list-renderer, #content") ?? panel;
        return Boolean(list.querySelector("ytd-continuation-item-renderer, yt-content-loading-renderer"));
    }

    function scrollContainer(row, panel) {
        let fallback = null;
        for (let node = row.parentElement; node; node = node.parentElement) {
            if (/^(auto|scroll|overlay)$/.test(getComputedStyle(node).overflowY) && node.clientHeight > 0) {
                if (node.scrollHeight > node.clientHeight + scrollTolerance) return node;
                fallback ??= node;
            }
            if (node === panel) break;
        }
        return fallback;
    }

    function captionText(element) {
        if (!element) return "";
        return Array.from(element.childNodes, node => {
            if (node.nodeType === 3) return node.nodeValue;
            if (node.localName === "br") return " ";
            return node.nodeType === 1 ? captionText(node) : "";
        }).join("");
    }

    function readRow(row, offset) {
        const modern = row.localName === modernRow;
        const text = row.querySelector(modern
            ? ".ytAttributedStringHost, .yt-core-attributed-string[role='text'], span[role='text']"
            : ".segment-text");
        const timestamp = row.querySelector(modern ? ".ytwTranscriptSegmentViewModelTimestamp" : ".segment-timestamp");
        return {
            text: captionText(text).replace(/[ \t]*[\r\n]+[ \t]*/g, " ").trim(),
            time: timestamp?.textContent.trim() ?? "",
            offset,
            index: Number(row.getAttribute("aria-posinset")),
            total: Number(row.getAttribute("aria-setsize")),
        };
    }

    function visibleRows(panel, scroller) {
        const top = scroller ? scroller.getBoundingClientRect().top + scroller.clientTop : -Infinity;
        const bottom = scroller ? top + scroller.clientHeight : Infinity;
        const rows = [];
        for (const row of rowsIn(panel)) {
            const rect = row.getBoundingClientRect();
            if (rect.bottom <= rect.top || rect.bottom <= top || rect.top >= bottom) continue;
            rows.push(readRow(row, scroller ? rect.top - top + scroller.scrollTop : 0));
        }
        return rows;
    }

    function matchingRows(left, right) {
        if (left.text !== right.text || left.time !== right.time) return false;
        if (left.index > 0 && right.index > 0) return left.index === right.index;
        return Math.abs(left.offset - right.offset) <= scrollTolerance;
    }

    function appendSnapshot(cues, previous, current) {
        for (let overlap = Math.min(previous.length, current.length); overlap > 0; overlap -= 1) {
            if (current.slice(0, overlap).every((row, i) => matchingRows(previous[previous.length - overlap + i], row))) {
                for (const row of current.slice(overlap)) cues.push(row);
                return;
            }
        }
        throw new TranscriptError("incomplete");
    }

    async function settledRows(panel, scroller, position, watch) {
        let lastSignature;
        let stableSince;
        if (scroller) scroller.scrollTop = position;

        return waitFor(() => {
            if (!panel.isConnected || panel.getAttribute("visibility") !== expanded) throw new TranscriptError("incomplete");
            if (panel.querySelector("input[type='search'], ytd-transcript-search-box-renderer input")?.value.trim()) {
                throw new TranscriptError("filtered");
            }

            const viewport = scroller?.clientHeight ?? 0;
            const max = scroller ? Math.max(0, scroller.scrollHeight - viewport) : 0;
            const top = scroller?.scrollTop ?? 0;
            if (panelLoading(panel) || Math.abs(top - Math.min(position, max)) > scrollTolerance) {
                lastSignature = undefined;
                return null;
            }
            const rows = visibleRows(panel, scroller);
            if (!rows.length || rows.some(row => !row.text)) {
                lastSignature = undefined;
                return null;
            }

            const time = performance.now();
            const signature = JSON.stringify([top, max, rows]);
            if (signature !== lastSignature) {
                stableSince = time;
                lastSignature = signature;
            }
            const atEnd = max - top <= scrollTolerance;
            if (time - stableSince < (atEnd ? 360 : 120)) return null;
            return { rows, top, max, viewport };
        }, 10_000, watch);
    }

    async function collectTranscript() {
        const watch = await waitFor(() => Array.from(document.querySelectorAll("ytd-watch-flexy[video-id]"))
            .find(node => node.getAttribute("video-id") === videoId), 5_000);
        if (!watch) throw new TranscriptError("timeout");
        renderedWatch = watch;

        const initialPanel = openPanel(watch);
        if (!initialPanel || (!rowsIn(initialPanel).length && !panelLoading(initialPanel))) {
            const showButton = () => watch.querySelector("ytd-video-description-transcript-section-renderer button, ytd-video-description-transcript-section-renderer [role='button']");
            if (!showButton()) watch.querySelector("#description-inline-expander #expand")?.click();
            const button = await waitFor(showButton, 5_000, watch);
            if (!button && !initialPanel) throw new TranscriptError("unavailable");
            button?.click();
        }

        const panel = await waitFor(() => openPanel(watch), 10_000, watch);
        if (!panel) throw new TranscriptError("timeout");
        const firstRow = await waitFor(() => rowsIn(panel)[0], 10_000, watch);
        if (!firstRow) throw new TranscriptError("timeout");

        const scroller = scrollContainer(firstRow, panel);
        const originalScroll = scroller?.scrollTop;
        const cues = [];
        let previous;
        let position = 0;

        try {
            while (performance.now() < deadline) {
                const snapshot = await settledRows(panel, scroller, position, watch);
                if (!snapshot) break;
                if (previous) appendSnapshot(cues, previous, snapshot.rows);
                else for (const row of snapshot.rows) cues.push(row);

                if (snapshot.max - snapshot.top <= scrollTolerance) {
                    if (cues.some((cue, index) => (cue.total > 0 && cue.total !== cues.length) || (cue.index > 0 && cue.index !== index + 1))) {
                        throw new TranscriptError("incomplete");
                    }
                    return cues.map(cue => cue.text).join("\n");
                }

                previous = snapshot.rows;
                position = Math.min(snapshot.max, snapshot.top + Math.max(2, Math.floor(snapshot.viewport * 0.6)));
            }
            throw new TranscriptError(performance.now() >= deadline || !cues.length ? "timeout" : "incomplete");
        } finally {
            if (scroller && panel.isConnected && videoIdFromURL() === videoId) scroller.scrollTop = originalScroll;
        }
    }

    let result = "pending";
    const task = {
        pending: () => result === "pending" && performance.now() < deadline,
        take(requestToken) {
            if (requestToken !== token) return "page-changed";
            try {
                verifyVideo(renderedWatch);
            } catch {
                result = "page-changed";
            }
            if (result === "pending") return result;
            if (window[slot] === task) delete window[slot];
            return result;
        },
    };
    window[slot] = task;
    window.setTimeout(() => {
        if (window[slot] === task) delete window[slot];
    }, duration + 15_000);
    collectTranscript().then(
        text => { result = "ok\n" + text; },
        error => { result = error instanceof TranscriptError ? error.message : "unexpected"; },
    );
    return "pending";
})
