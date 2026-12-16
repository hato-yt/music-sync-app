"use strict";

const HOST_NAME = "com.appname.helper";

const els = {
  title: document.getElementById("title"),
  subtitle: document.getElementById("subtitle"),
  download: document.getElementById("download"),
  enqueue: document.getElementById("enqueue"),
  progress: document.getElementById("progress"),
  bar: document.getElementById("bar"),
  status: document.getElementById("status"),
  detail: document.getElementById("detail"),
  footnote: document.getElementById("footnote"),
};

let busy = false;
let currentUrl = null;

function isWatchUrl(raw) {
  let url;
  try {
    url = new URL(raw);
  } catch (_) {
    return false;
  }
  if (url.protocol !== "https:" && url.protocol !== "http:") return false;
  if (url.hostname === "youtu.be") {
    return /^[A-Za-z0-9_-]{11}$/.test(url.pathname.slice(1));
  }
  const host = url.hostname.replace(/^(www|m|music)\./, "");
  if (host !== "youtube.com") return false;
  if (url.pathname === "/watch") return /^[A-Za-z0-9_-]{11}$/.test(url.searchParams.get("v") || "");
  if (/^\/shorts\/[A-Za-z0-9_-]{11}$/.test(url.pathname)) return true;
  return false;
}

function setStatus(text) {
  els.status.textContent = text;
}

function setDetail(text, cls) {
  els.detail.textContent = text;
  els.detail.className = cls || "";
}

function resetResultUi() {
  els.progress.style.display = "none";
  els.bar.style.width = "0%";
  setDetail("", "");
}

function setBusy(on) {
  busy = on;
  els.download.disabled = on;
  els.enqueue.disabled = on;
  els.download.textContent = on ? "処理中…" : "PCへ取り込む";
}

function connectionErrorMessage(chromeError) {
  const err = chromeError || "";
  if (err.includes("forbidden")) {
    return "ヘルパーへのアクセスが拒否されました。register-host.bat にこの拡張機能のIDを渡して再実行してください（README参照）。";
  }
  if (err.includes("not found")) {
    return "ヘルパーが登録されていません。helper\\native-messaging\\register-host.bat を実行してください（README参照）。";
  }
  if (err.includes("exited") || err.includes("communicating")) {
    return "ヘルパーが起動した途中で終了しました。helper\\native-messaging\\run-helper.bat をコマンドプロンプトで手動実行してエラーを確認してください。";
  }
  return `ヘルパーと接続できませんでした: ${err || "不明なエラー"}`;
}

function runHost(request, onMessage) {
  return new Promise((resolve) => {
    let settled = false;
    const port = chrome.runtime.connectNative(HOST_NAME);
    const finish = (result) => {
      if (settled) return;
      settled = true;
      try {
        port.disconnect();
      } catch (_) {
      }
      resolve(result);
    };
    port.onMessage.addListener((message) => {
      const type = message && message.type;
      onMessage(message);
      if (type === "done" || type === "error" || type === "queued" || type === "duplicate") {
        finish(type);
      }
    });
    port.onDisconnect.addListener(() => {
      if (settled) return;
      const chromeError = (chrome.runtime.lastError && chrome.runtime.lastError.message) || "";
      onMessage({ type: "error", message: connectionErrorMessage(chromeError) });
      finish("error");
    });
    port.postMessage(request);
  });
}

function handleMessage(message) {
  const type = message && message.type;
  if (type === "progress") {
    els.progress.style.display = "block";
    els.bar.style.width = typeof message.percent === "number" ? `${message.percent}%` : "100%";
    setStatus(message.message || "処理中…");
    return;
  }
  if (type === "done") {
    els.progress.style.display = "block";
    els.bar.style.width = "100%";
    setStatus("完了しました");
    setDetail(`video_id: ${message.video_id || "?"}\n同期フォルダの tracks / audio / thumbs に保存されました。`, "ok");
    return;
  }
  if (type === "error") {
    setStatus("失敗しました");
    setDetail(message.message || "不明なエラー", "err");
    return;
  }
  if (type === "queued") {
    setStatus("キューに追加しました");
    setDetail(`request_id: ${message.request_id || "?"}\nqueue/ にリクエストを保存しました。PCヘルパーのキュー監視（--queue-watch）が処理します。`, "ok");
    return;
  }
  if (type === "duplicate") {
    setStatus("同じリクエストが既にキューにあります");
    setDetail(`request_id: ${message.request_id || "?"}`, "");
    return;
  }
  if (type === "pong") {
    setStatus("ヘルパー接続OK");
    setDetail(`version: ${message.version || "?"}`, "ok");
  }
}

async function onDownloadClick() {
  if (busy || !currentUrl) return;
  setBusy(true);
  resetResultUi();
  setStatus("ヘルパーに接続中…");
  try {
    await runHost({ type: "download", url: currentUrl }, handleMessage);
  } finally {
    setBusy(false);
  }
}

async function onEnqueueClick() {
  if (busy || !currentUrl) return;
  setBusy(true);
  resetResultUi();
  setStatus("ヘルパーに接続中…");
  try {
    await runHost({ type: "enqueue", url: currentUrl }, handleMessage);
  } finally {
    setBusy(false);
  }
}

async function init() {
  let tab = null;
  try {
    [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  } catch (_) {
  }
  const url = (tab && tab.url) || "";
  currentUrl = isWatchUrl(url) ? url : null;
  if (!currentUrl) {
    els.title.textContent = "このページでは使用できません";
    els.subtitle.textContent = "YouTubeの動画ページ（youtube.com/watch 等）で開いてください。";
    els.download.style.display = "none";
    els.enqueue.style.display = "none";
    setStatus("待機中");
    els.footnote.textContent = "";
    return;
  }
  els.title.textContent = (tab && tab.title) || url;
  els.subtitle.textContent = currentUrl;
  els.download.disabled = false;
  els.enqueue.disabled = false;
  els.download.addEventListener("click", onDownloadClick);
  els.enqueue.addEventListener("click", onEnqueueClick);
}

document.addEventListener("DOMContentLoaded", init);
