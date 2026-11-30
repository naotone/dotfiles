const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { runInNewContext } = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

const script = readFileSync(join(__dirname, "../../../raycast/lib/youtube-transcript.js"), "utf8");
const currentVideo = "abc12345678";
const currentURL = "https://www.youtube.com/watch?v=" + currentVideo;
const slot = "__raycastYouTubeTranscript";

function makePage(options = {}) {
    const cues = options.cues ?? [
        ["0:00", "最初の行"],
        ["0:02", "Same phrase"],
        ["0:02", "Same phrase"],
        ["0:07", "最後の行 🌊"],
    ];
    const modern = options.modern ?? true;
    const viewport = 90;
    let clock = 0;
    let scrollTop = options.scrollTop ?? 0;
    let open = options.open ?? true;
    let expanded = options.expanded ?? true;
    let chapters = options.chapters ?? false;
    let videoId = options.videoId ?? currentVideo;
    let clicked = 0;
    const location = { href: options.url ?? currentURL };
    const textNode = (textContent) => ({
        textContent,
        childNodes: [{ nodeType: 3, nodeValue: textContent }],
    });

    const expand = { click() { expanded = true; } };
    const showTranscript = { click() { open = true; chapters = false; clicked += 1; } };
    const panel = {
        isConnected: true,
        getAttribute(name) {
            if (name === "visibility") return open ? "ENGAGEMENT_PANEL_VISIBILITY_EXPANDED" : "ENGAGEMENT_PANEL_VISIBILITY_HIDDEN";
            if (name === "target-id") return "engagement-panel-searchable-transcript";
            return null;
        },
        querySelector(selector) {
            if (selector.includes("input")) return options.search ? { value: options.search } : null;
            if (selector.includes("continuation") && options.loading) return {};
            return null;
        },
        querySelectorAll(selector) {
            if (!open || chapters || (modern ? !selector.includes("transcript-segment-view-model") : !selector.includes("ytd-transcript-segment-renderer"))) return [];
            return rows.filter((row, index) => {
                if (options.gap && scrollTop > 0 && index < 3) return false;
                if (!options.virtual) return true;
                return (index + 1) * 30 > scrollTop && index * 30 < scrollTop + viewport;
            });
        },
    };
    const scroller = {
        get scrollTop() { return scrollTop; },
        set scrollTop(value) {
            scrollTop = Math.min(Math.max(0, value), Math.max(0, this.scrollHeight - viewport));
            if (options.navigateOnScroll && scrollTop > 0) location.href = "https://www.youtube.com/watch?v=different";
        },
        clientHeight: viewport,
        clientTop: 0,
        get scrollHeight() { return Math.max(cues.length * 30, viewport); },
        parentElement: panel,
        getBoundingClientRect: () => ({ top: 100 }),
    };
    const rows = cues.map(([timestamp, text], index) => ({
        parentElement: scroller,
        localName: modern ? "transcript-segment-view-model" : "ytd-transcript-segment-renderer",
        getAttribute(name) { return options.total && name === "aria-setsize" ? String(options.total) : null; },
        getBoundingClientRect() {
            const top = 100 + index * 30 - scrollTop;
            return { top, bottom: top + 30 };
        },
        querySelector(selector) {
            if (selector.includes("Timestamp") || selector.includes("segment-timestamp")) return textNode(timestamp);
            if (selector.includes("segment-text") || selector.includes("role=") || selector.includes("AttributedString")) return textNode(text);
            return null;
        },
    }));
    const watch = {
        isConnected: true,
        getAttribute: (name) => name === "video-id" ? videoId : null,
        querySelectorAll: () => [panel],
        querySelector(selector) {
            if (selector.includes("transcript-section")) return !options.noButton && expanded ? showTranscript : null;
            if (selector.includes("#expand")) return !expanded ? expand : null;
            return null;
        },
    };
    const document = { querySelectorAll: () => [watch] };
    const window = { setTimeout() {} };
    const context = {
        document, window, location, URL,
        performance: { now: () => clock },
        getComputedStyle: (node) => ({ overflowY: node === scroller ? "auto" : "visible" }),
        setTimeout(callback, delay) {
            queueMicrotask(() => {
                clock += delay;
                if (options.renderAfter && clock >= options.renderAfter) videoId = currentVideo;
                callback();
            });
        },
    };

    return {
        run: runInNewContext(script, context),
        window, location,
        get scrollTop() { return scrollTop; },
        get clicks() { return clicked; },
    };
}

async function collect(page) {
    assert.equal(page.run("test-token"), "pending");
    const task = page.window[slot];
    await new Promise(setImmediate);
    const result = task.take("test-token");
    assert.equal(page.window[slot], undefined);
    return result;
}

test("opens a legacy transcript from the collapsed description", async () => {
    const page = makePage({ modern: false, open: false, expanded: false });
    assert.equal(await collect(page), "ok\n最初の行\nSame phrase\nSame phrase\n最後の行 🌊");
    assert.equal(page.clicks, 1);
});

test("switches the open video panel from chapters to the transcript", async () => {
    const page = makePage({ chapters: true });
    assert.match(await collect(page), /^ok\n最初の行/);
    assert.equal(page.clicks, 1);
});

test("reads an open modern virtual list from top to bottom and restores the scroll position", async () => {
    const cues = Array.from({ length: 18 }, () => ["0:10", "繰り返し"]);
    cues[0] = ["0:00", "開始"];
    cues[17] = ["9:00", "The final line 🌊"];
    const page = makePage({ cues, virtual: true, scrollTop: 155, total: cues.length });
    assert.equal(await collect(page), "ok\n" + cues.map(([, text]) => text).join("\n"));
    assert.equal(page.clicks, 0);
    assert.equal(page.scrollTop, 155);
});

test("waits for the watch view to catch up to the URL", async () => {
    const page = makePage({ videoId: "previous-video", renderAfter: 250 });
    assert.match(await collect(page), /^ok\n最初の行/);
});

test("rejects an unrelated tab and video changes", async () => {
    assert.equal(makePage({ url: "https://www.youtube.com.example/watch?v=x" }).run("test-token"), "unsupported");
    assert.equal(await collect(makePage({ navigateOnScroll: true })), "page-changed");
    assert.equal(await collect(makePage({ videoId: "previous-video" })), "timeout");
});

test("rejects missing, filtered, or incomplete transcripts", async () => {
    assert.equal(await collect(makePage({ open: false, noButton: true })), "unavailable");
    assert.equal(await collect(makePage({ search: "phrase" })), "filtered");
    assert.equal(await collect(makePage({ gap: true })), "incomplete");
    assert.equal(await collect(makePage({ total: 20 })), "incomplete");
    assert.equal(await collect(makePage({ loading: true })), "timeout");
});

test("isolates concurrent runs and checks the video again before returning text", async () => {
    const page = makePage();
    assert.equal(page.run("test-token"), "pending");
    assert.equal(page.run("other-token"), "busy");
    const task = page.window[slot];
    assert.equal(task.take("other-token"), "page-changed");
    await new Promise(setImmediate);
    page.location.href = "https://www.youtube.com/watch?v=next-video";
    assert.equal(task.take("test-token"), "page-changed");
});
