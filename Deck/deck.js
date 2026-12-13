"use strict";

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));
const icon = name => '<svg aria-hidden="true"><use href="#' + name + '"/></svg>';
const slides = $$(".slide");
const number = value => String(value).padStart(2, "0");
const index = $("#contents");
const script = $("#script");
const stage = $("#stage");
let current = 0;

slides.forEach((slide, i) => {
  slide.setAttribute("role", "group");
  slide.setAttribute("aria-roledescription", "slide");
  slide.setAttribute("aria-label", (i + 1) + " of " + slides.length + ", " + slide.dataset.name);
  const entry = document.createElement("button");
  entry.dataset.go = slide.id;
  entry.innerHTML = "<span>" + number(i + 1) + "</span>" + slide.dataset.name;
  $("#index-list").append(entry);
  const segment = document.createElement("button");
  segment.dataset.go = slide.id;
  segment.setAttribute("aria-label", "Slide " + (i + 1) + ", " + slide.dataset.name);
  segment.title = slide.dataset.name;
  $("#progress").append(segment);
});
$("#total").textContent = number(slides.length);

function present() {
  const i = slides.findIndex(s => "#" + s.id === location.hash);
  current = Math.max(0, i);
  const slide = slides[current];
  slides.forEach(s => s.classList.toggle("active", s === slide));
  $("#current").textContent = number(current + 1);
  $("#previous").disabled = current === 0;
  const last = current === slides.length - 1;
  const next = $("#forward");
  next.innerHTML = icon(last ? "again" : "next");
  next.title = last ? "Restart deck" : "Next slide";
  next.setAttribute("aria-label", next.title);
  ["#progress", "#index-list"].forEach(id => {
    $$("button", $(id)).forEach((button, j) => {
      if (j === current) button.setAttribute("aria-current", "step");
      else button.removeAttribute("aria-current");
      button.classList.toggle("past", j < current);
    });
  });
  stage.scrollTop = 0;
  document.title = slide.dataset.name + " · Queue Lab";
  $("#announce").textContent = "Slide " + (current + 1) + " of " + slides.length + ". " + slide.dataset.name;
  $("#notes-title").textContent = slide.dataset.name;
  $("#notes-body").replaceChildren(...$("aside", slide).textContent.trim().split(/\n\n/).map(text => {
    const p = document.createElement("p");
    p.textContent = text;
    return p;
  }));
}

function go(i) {
  if (i >= 0 && i < slides.length) location.hash = slides[i].id;
}
window.addEventListener("hashchange", present);
$("#previous").onclick = () => go(current - 1);
$("#forward").onclick = () => go((current + 1) % slides.length);
$("#overview").onclick = () => {
  index.showModal();
  $("[aria-current]", index).focus();
};
$("#speaker").onclick = () => script.showModal();
$("#print").onclick = () => { index.close(); window.print(); };
$$("dialog").forEach(dialog => {
  $("[data-close]", dialog).onclick = () => dialog.close();
  dialog.addEventListener("click", event => {
    if (event.target !== dialog) return;
    const r = dialog.getBoundingClientRect();
    if (event.clientX < r.left || event.clientX > r.right || event.clientY < r.top || event.clientY > r.bottom) dialog.close();
  });
});
$$("[data-go]").forEach(button => {
  button.onclick = () => {
    if (index.open) index.close();
    location.hash = button.dataset.go;
  };
});
const fullscreen = $("#fullscreen");
if (!document.fullscreenEnabled) fullscreen.hidden = true;
fullscreen.onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch { fullscreen.hidden = true; }
};
document.addEventListener("fullscreenchange", () => {
  const active = !!document.fullscreenElement;
  fullscreen.innerHTML = icon(active ? "shrink" : "expand");
  const label = active ? "Exit fullscreen" : "Enter fullscreen";
  fullscreen.title = label + " (F)";
  fullscreen.setAttribute("aria-label", label);
});

document.addEventListener("keydown", event => {
  if (event.altKey || event.ctrlKey || event.metaKey) return;
  const key = event.key.toLowerCase();
  if (index.open || script.open) {
    if (key === "n" && script.open) script.close();
    if (key === "o" && index.open) index.close();
    return;
  }
  if (key === " " && event.target.closest("button,a")) return;
  switch (key) {
    case "arrowright": case "pagedown": case " ": go(current + 1); break;
    case "arrowleft": case "pageup": go(current - 1); break;
    case "home": go(0); break;
    case "end": go(slides.length - 1); break;
    case "n": $("#speaker").click(); break;
    case "o": $("#overview").click(); break;
    case "f": if (!fullscreen.hidden) fullscreen.click(); break;
    default: return;
  }
  event.preventDefault();
});
let start;
stage.addEventListener("touchstart", event => {
  start = event.touches.length === 1 && !event.target.closest("button, a, pre") ? event.touches[0] : null;
}, {passive:true});
stage.addEventListener("touchend", event => {
  if (!start) return;
  const dx = event.changedTouches[0].clientX - start.clientX;
  const dy = event.changedTouches[0].clientY - start.clientY;
  if (Math.abs(dx) > 54 && Math.abs(dx) > 1.75 * Math.abs(dy)) go(current - Math.sign(dx));
  start = null;
}, {passive:true});

const source = {
  owned: {
    row: [String.raw`// State
@ObservationStateIgnored
@QueuedPresentation var failure: String?

// When a download fails
state.$failure.append(title)

// On Retry
case let .failure(.presented(id, .retryTapped)):
  state.retries += 1
  state.$failure.remove(id)`, "OwnedDownloadRow · Swift excerpts"],
    view: [String.raw`// The row supplies the presentation
.toast(item: $store.scope(
  \.$failure, action: \.failure
)) { title, send, dismiss in
  DownloadFailureToast(
    title: title,
    retry: { send(.retryTapped) },
    dismiss: dismiss
  )
}`, "OwnedDownloadView · Swift excerpt"],
    parent: [String.raw`// Downloads registers its rows
.forEach(\.rows, action: \.rows) {
  OwnedDownloadRow()
}

// Screen installs the queue and routes
.presentationQueue(
  \.queue, action: \.queue,
  presentations: Self.presentations
)`, "OwnedDownloadsFeature + OwnedScreenFeature"]
  },
  notices: {
    row: [String.raw`@Dependency(\.notices) var notices

// In the row’s effect
if await notices.request(
  .downloadFailed(file: file)
) == .retryTapped {
  await send(.retryTapped)
}

// In the row’s reducer
case .retryTapped:
  state.retries += 1`, "NoticeDownloadRow · Swift excerpts"],
    view: [String.raw`// The screen supplies the presentation
DownloadFailureToast(
  title: request.intent.title,
  retry: {
    store.send(.retry(request.id))
  },
  dismiss: dismiss
)

// One host per workspace
.queuedPresentationHost(queue,
  isSelected: queue.visibility != .offscreen)`, "NoticeSlots · Swift excerpts"],
    parent: [String.raw`// The screen composes the queue
Scope(state: \.queue, action: \.queue) {
  Queue()
}

// Each visit gets a new client
Scope(state: \.workspace, action: \.workspace) {
  NoticeWorkspaceFeature()
}
.transformDependency(\.notices) {
  $0 = currentVisit.value?.client ?? .liveValue
}`, "NoticeScreenFeature · Swift excerpt"]
  }
};
$$(".snippet").forEach(panel => {
  const tabs = $$("[data-tab]", panel);
  let activeTab;
  function select(tab) {
    $("pre", panel).scrollLeft = 0;
    if (tab === activeTab) return;
    activeTab = tab;
    tabs.forEach(t => t.setAttribute("aria-pressed", String(t === tab)));
    const [text, label] = source[panel.dataset.code][tab.dataset.tab];
    const code = $("code", panel);
    code.textContent = text;
    code.innerHTML = code.innerHTML.replace(/(\/\/[^\n]*)|(@\w+|\b(?:if|case|let|in|var|await)\b)|(\.[a-zA-Z]+|\b[A-Z]\w+\b)/g,
      (match, comment, keyword) => '<span class="' + (comment ? "comment" : keyword ? "keyword" : "token") + '">' + match + "</span>");
    $(".code-foot", panel).textContent = label;
  }
  tabs.forEach(t => t.onclick = () => select(t));
  select(tabs[0]);
});

const files = ["Field notes.pdf", "Trail map.pdf"];
const counters = $$("#retry-demo .file b");
let fileIndex, retried;
function showRetry() {
  const output = $("#retry-output");
  const restoreFocus = output.contains(document.activeElement);
  const wait = $("#retry-wait");
  const prompt = $("#retry-instruction");
  counters.forEach((node, i) => node.textContent = retried.includes(files[i]) ? 1 : 0);
  if (fileIndex < files.length) {
    const file = files[fileIndex];
    prompt.textContent = fileIndex === 0 ? "Dismiss the first toast. Then retry Trail map." : "Trail map has the bottom spot. Tap Retry to see which row changes.";
    wait.textContent = fileIndex === 0 ? "2 · Trail map, then history" : "1 · Activity history";
    output.innerHTML = '<div class="toast"><span>' + file + ' failed</span><button>Retry</button><button aria-label="Dismiss ' + file + '">' + icon("x") + '</button></div>';
    const [retry, dismiss] = $$("button", output);
    retry.onclick = () => { retried.push(file); fileIndex++; showRetry(); };
    dismiss.onclick = () => { fileIndex++; showRetry(); };
  } else {
    wait.textContent = "0";
    prompt.textContent = retried.length === 0 ? "Both toasts were dismissed. Neither row retried." :
      retried.length === 1 ? "Only " + retried[0] + " retried. Its row received the response." :
      "Each row received its own Retry action exactly once.";
    output.innerHTML = '<div class="modal-demo history"><strong>Activity history</strong>' +
      files.map(file => "<span>" + file + " failed</span>").join("") +
      retried.map(file => "<span>Retried " + file + "</span>").join("") + '<button>Close</button></div>';
    $("button", output).onclick = () => {
      output.innerHTML = '<p class="empty">Queue clear</p>';
      replayRetry.focus({preventScroll:true});
    };
  }
  if (restoreFocus) $("button", output).focus({preventScroll:true});
}
const replayRetry = $('[data-reset="retry"]');
replayRetry.onclick = () => { fileIndex = 0; retried = []; showRetry(); };
replayRetry.click();

const examples = {
  together: ["Each toast has its own position. Dismiss one and the other two stay visible.", ["Top", "Center", "Bottom"]],
  bottom: ["All three need the bottom position. Dismiss the current toast to grant the next one a turn.", ["Bottom", "Bottom", "Bottom"]],
  toast: ["The sheet waits for the toast to leave. Dismiss the toast to release the sheet.", ["Bottom", "Sheet"]],
  overlay: ["The overlay and sheet share one modal slot. Close history to let the sheet appear.", ["History", "Sheet"]]
};
const modes = $$(".scenarios button");
const labOutput = $("#lab-output");
let scenario, pending;
function showLab() {
  const visible = scenario === "together" ? pending : pending.slice(0, 1);
  const waiting = pending.slice(visible.length);
  $("#lab-wait").textContent = String(waiting.length) + (waiting.length ? " · " + waiting.map(item => item.name).join(", ") : "");
  labOutput.replaceChildren();
  if (!visible.length) {
    labOutput.innerHTML = '<p class="empty">Queue clear</p>';
    return;
  }
  for (const item of visible) {
    const view = document.createElement("div");
    if (item.slot === "Sheet" || item.slot === "History") {
      const sheet = item.slot === "Sheet";
      view.className = "modal-demo" + (sheet ? " sheet" : "");
      view.innerHTML = sheet ? "<b>Sequence complete</b><button>Done</button>" : "<b>Activity history</b><button>Close history</button>";
    } else {
      view.className = "toast";
      view.style.gridRow = {Top:1, Center:2, Bottom:3}[item.slot];
      view.innerHTML = icon("tick") + "<span>" + item.name + '</span><button aria-label="Dismiss ' + item.name + '">' + icon("x") + "</button>";
    }
    $("button", view).onclick = () => {
      const restoreFocus = view.contains(document.activeElement);
      pending = pending.filter(request => request !== item);
      if (scenario === "together") {
        view.remove();
        if (!pending.length) showLab();
      } else showLab();
      if (restoreFocus) {
        const next = $("button", labOutput) || $('[data-reset="lab"]');
        next.focus({preventScroll:true});
      }
    };
    labOutput.append(view);
  }
}
function play(mode) {
  scenario = mode;
  modes.forEach(b => b.setAttribute("aria-pressed", String(b.dataset.mode === mode)));
  const [copy, slots] = examples[mode];
  $("#scenario-copy").textContent = copy;
  pending = slots.map((slot, i) => {
    let name = slot;
    if (mode === "bottom") name = "Toast " + (i + 1) + " of " + slots.length;
    if (mode === "together") name = "Toast " + (i + 1) + " · " + slot;
    if (mode === "toast" && i === 0) name = "Next up · Sheet";
    return {slot, name};
  });
  showLab();
}
modes.forEach(b => b.onclick = () => play(b.dataset.mode));
$('[data-reset="lab"]').onclick = () => play(scenario);
play("together");
present();
