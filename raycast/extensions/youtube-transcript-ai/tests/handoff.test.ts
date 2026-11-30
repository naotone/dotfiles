import { mkdtemp, readFile, readdir, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import manifest from "../package.json";
import { copyPromptAndOpenChat, prepareChatHandoff } from "../src/handoff";

const directories: string[] = [];

async function newDirectory() {
  const directory = await mkdtemp(join(tmpdir(), "transcript handoff #"));
  directories.push(directory);
  return directory;
}

afterEach(async () => {
  await Promise.all(directories.splice(0).map((directory) => rm(directory, { recursive: true, force: true })));
});

describe("Raycast AI Chat handoff", () => {
  it("preserves the output-language setting and keeps model selection in AI Chat", () => {
    const command = manifest.commands[0];
    expect(command.title).toBe("Summarize YouTube Transcript");
    expect(command.preferences.map(({ name, default: value }) => [name, value])).toEqual([
      ["outputLanguage", "Japanese"],
    ]);
  });

  it("includes a short transcript, its original order, and continuation instructions in the prompt", async () => {
    const directory = await newDirectory();
    const result = await prepareChatHandoff("始まり\r\nAgain\r\nAgain\n最後 🌊\n", "French", directory, new AbortController().signal);

    expect(result).toEqual({
      kind: "inline",
      lineCount: 4,
      prompt: expect.stringContaining("[1] 始まり\n[2] Again\n[3] Again\n[4] 最後 🌊"),
      chatURL: "raycast://extensions/raycast/ai/ai-chat",
    });
    expect(result.prompt).toContain("French");
    expect(result.prompt).toContain("要約");
    expect(result.prompt).toContain("全文翻訳");
    expect(result.prompt).toContain("次は");
    await expect(readdir(directory)).resolves.toEqual([]);
  });

  it("puts a long transcript into a private attachment and passes only its path to AI Chat", async () => {
    const directory = await newDirectory();
    const transcript = "🌊".repeat(21_000) + "\nThe final cue";
    const result = await prepareChatHandoff(transcript, "Japanese", directory, new AbortController().signal);

    expect(result.kind).toBe("attachment");
    if (result.kind !== "attachment") throw new Error("Expected a text attachment");
    const url = new URL(result.chatURL);
    expect(url.host).toBe("ai-chat");
    expect(url.pathname).toBe("/add-attachment");
    expect(url.searchParams.get("filepath")).toBe(result.filePath);
    expect(result.prompt).toContain(basename(result.filePath));
    expect(result.prompt).toContain("2");
    expect(result.prompt).not.toContain("The final cue");
    await expect(readFile(result.filePath, "utf8")).resolves.toBe("[1] " + transcript.replace("\n", "\n[2] "));
    expect((await stat(result.filePath)).mode & 0o777).toBe(0o600);
  });

  it.each([
    ["inline", "A transcript line"],
    ["attachment", "文".repeat(41_000)],
  ])("copies the prepared %s prompt before opening the appropriate AI Chat URL", async (kind, transcript) => {
    const directory = await newDirectory();
    const handoff = await prepareChatHandoff(transcript, "Japanese", directory, new AbortController().signal);
    const actions: Array<[string, string]> = [];
    const copy = async (text: string) => { actions.push(["copy", text]); };
    const open = async (url: string) => { actions.push(["open", url]); };

    expect(handoff.kind).toBe(kind);
    await copyPromptAndOpenChat(handoff, copy, open);

    expect(actions).toEqual([["copy", handoff.prompt], ["open", handoff.chatURL]]);
  });

  it("keeps the prompt available when copying fails and does not open AI Chat", async () => {
    const directory = await newDirectory();
    const handoff = await prepareChatHandoff("A transcript line", "Japanese", directory, new AbortController().signal);
    const failure = new Error("Clipboard is unavailable");
    const copy = vi.fn().mockRejectedValue(failure);
    const open = vi.fn();

    await expect(copyPromptAndOpenChat(handoff, copy, open)).rejects.toBe(failure);
    expect(copy).toHaveBeenCalledExactlyOnceWith(handoff.prompt);
    expect(open).not.toHaveBeenCalled();
  });

  it("leaves no files behind for an empty transcript or a cancelled request", async () => {
    const directory = await newDirectory();
    const signal = new AbortController().signal;
    await expect(prepareChatHandoff(" \r\n", "Japanese", directory, signal)).rejects.toThrow();
    await expect(prepareChatHandoff("文".repeat(45_000), "Japanese", directory, AbortSignal.abort()))
      .rejects.toHaveProperty("name", "AbortError");
    await expect(readdir(directory)).resolves.toEqual([]);
  });
});
