import {
  Action, ActionPanel, Clipboard, Detail, environment, getPreferenceValues, open, openCommandPreferences, showToast, Toast,
} from "@raycast/api";
import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { useEffect, useState } from "react";
import { copyPromptAndOpenChat, prepareChatHandoff, type ChatHandoff } from "./handoff";

const exec = promisify(execFile);

async function readTranscript(signal: AbortSignal): Promise<string> {
  const script = join(homedir(), ".dotfiles", "raycast", "copy-youtube-transcript.sh");
  try {
    const { stdout } = await exec("/bin/bash", [script, "--stdout"], {
      encoding: "utf8",
      maxBuffer: 16 * 1024 * 1024,
      timeout: 120_000,
      signal,
    });
    return stdout;
  } catch (error) {
    signal.throwIfAborted();
    if (error && typeof error === "object" && "stderr" in error && typeof error.stderr === "string") {
      const message = error.stderr.trim();
      if (message) throw new Error(message);
    }
    throw new Error("Safariから文字起こしを取得できなかった");
  }
}

function plainMarkdown(text: string): string {
  return text
    .replace(/[\\`*_{}\[\]<>()#+\-.!|$]/g, "\\$&")
    .split(/\r?\n/)
    .join("  \n");
}

type View =
  | { loading: true }
  | { loading: false; markdown: string; handoff?: ChatHandoff };

export default function SummarizeTranscript() {
  const { outputLanguage } = getPreferenceValues<{ outputLanguage: string }>();
  const [view, setView] = useState<View>({ loading: true });
  const [generation, prepareAnotherVideo] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;

    async function prepare() {
      const transcript = await readTranscript(signal);
      const handoff = await prepareChatHandoff(transcript, outputLanguage, environment.supportPath, signal);
      signal.throwIfAborted();
      setView({
        loading: false,
        handoff,
        markdown: handoff.kind === "attachment"
          ? "AI Chatで添付を確認し、プロンプトを貼り付けて送信する。"
          : "AI Chatにプロンプトを貼り付けて送信する。",
      });
    }

    setView({ loading: true });
    void prepare().catch((error: unknown) => {
      if (!signal.aborted) {
        const message = error instanceof Error ? error.message : "プロンプトを準備できなかった";
        setView({ loading: false, markdown: plainMarkdown(message) });
      }
    });
    return () => controller.abort();
  }, [outputLanguage, generation]);

  async function copyAndOpen(handoff: ChatHandoff) {
    try {
      await copyPromptAndOpenChat(handoff, (text) => Clipboard.copy(text), open);
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "AI Chatへ引き継げなかった",
        message: error instanceof Error ? error.message : undefined,
      });
    }
  }

  const { loading } = view;
  const handoff = loading ? undefined : view.handoff;

  return (
    <Detail
      navigationTitle="Summarize YouTube Transcript"
      isLoading={loading}
      markdown={loading ? "Safariから文字起こしを取得中" : view.markdown}
      actions={
        <ActionPanel>
          {handoff && (
            <>
              <Action
                title={handoff.kind === "attachment" ? "Copy Prompt & Attach Transcript" : "Copy Prompt & Open AI Chat"}
                onAction={() => copyAndOpen(handoff)}
              />
              <Action.CopyToClipboard title="Copy Prompt" content={handoff.prompt} />
              {handoff.kind === "attachment" && <Action.ShowInFinder title="Show Transcript File" path={handoff.filePath} />}
            </>
          )}
          {!loading && <Action title="Prepare Current Video" onAction={() => prepareAnotherVideo((value) => value + 1)} />}
          <Action title="Configure Command" onAction={openCommandPreferences} />
        </ActionPanel>
      }
    />
  );
}
