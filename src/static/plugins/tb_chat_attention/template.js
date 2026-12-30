// Chat / messaging apps surfaced on the toolbar, identified by their executable name.
// Each app's icon is shown while it is running (tray icon or window), and breathes
// (blinks) while it requests attention — i.e. a tray icon blink or a flashing window.
// Note: the sandbox JS engine does not short-circuit `&&` / `||`, so any access to a
// possibly-null object must use `?.` or an explicit `if` instead of relying on short-circuit.
const CHAT_APPS = [
  { label: "WeChat", exes: ["wechat.exe", "weixin.exe"] },
  { label: "DingTalk", exes: ["dingtalk.exe"] },
  { label: "QQ", exes: ["qq.exe"] },
  { label: "WeCom", exes: ["wxwork.exe"] },
  { label: "Feishu", exes: ["feishu.exe", "lark.exe"] },
  { label: "TIM", exes: ["tim.exe"] },
  { label: "Telegram", exes: ["telegram.exe"] },
  { label: "Discord", exes: ["discord.exe"] },
  { label: "Slack", exes: ["slack.exe"] },
  { label: "Skype", exes: ["skype.exe"] },
];

function exeName(path) {
  if (!path) return "";
  const idx = path.lastIndexOf("\\");
  return (idx < 0 ? path : path.slice(idx + 1)).toLowerCase();
}

function matchApp(path) {
  const exe = exeName(path);
  if (!exe) return null;
  for (let i = 0; i < CHAT_APPS.length; i++) {
    if (CHAT_APPS[i].exes.indexOf(exe) !== -1) return CHAT_APPS[i];
  }
  return null;
}

let icons = [];
if (typeof trayIcons !== "undefined") {
  icons = Array.isArray(trayIcons) ? trayIcons : [];
}
let wins = [];
if (typeof windows !== "undefined") {
  wins = Array.isArray(windows) ? windows : [];
}

// Chat apps with a promoted tray icon are already shown on the toolbar by
// `@seelen/tb-system-tray` (with blinking: icon.isBlinking and full tray click actions).
// Mark them in a single pass over `icons` so we skip both their entry and button below.
const promoted = {};

// Group the tray icons and windows of each chat app by its label.
const entries = {};
function entryFor(app) {
  if (!entries[app.label]) {
    entries[app.label] = { app: app, icon: null, window: null };
  }
  return entries[app.label];
}

for (let i = 0; i < icons.length; i++) {
  const icon = icons[i];
  if (icon?.isVisible !== true) continue;
  const app = matchApp(icon.executablePath);
  if (!app) continue;
  if (icon.isPromoted === true) {
    promoted[app.label] = true;
    continue;
  }
  const entry = entryFor(app);
  // Prefer the blinking icon, then one with a real image.
  const prev = entry.icon;
  const prevHasImage = prev ? !!prev.iconPath : false;
  const hasImage = !!icon.iconPath;
  if (!prev || icon.isBlinking || (hasImage && !prevHasImage)) {
    entry.icon = icon;
  }
}

for (let i = 0; i < wins.length; i++) {
  const win = wins[i];
  if (!win) continue;
  const app = matchApp(win.process?.path);
  if (!app) continue;
  const entry = entryFor(app);
  if (!entry.window || win.attention !== "None") {
    entry.window = win;
  }
}

// Emit one button per running chat app in a stable order.
const items = [];
for (let a = 0; a < CHAT_APPS.length; a++) {
  const app = CHAT_APPS[a];
  if (promoted[app.label]) continue;
  const entry = entries[app.label];
  if (!entry) continue;

  const icon = entry.icon;
  const win = entry.window;
  const iconBlinking = icon ? !!icon.isBlinking : false;
  const attention = win ? win.attention : "None";
  const blinking = iconBlinking || attention === "Flashing" || attention === "Highlighted";

  let content = null;
  if (icon?.iconPath) {
    content = Image({
      path: icon.iconPath,
      version: icon.iconImageHash,
      isMask: icon.isGlyph,
    });
  } else if (win?.process?.path) {
    content = AppIcon({ path: win.process.path, umid: win.umid });
  }
  if (!content) continue;

  // Clicking a tray icon opens/focuses the app and clears its blinking state.
  let onClick = null;
  if (icon) {
    onClick = 'invoke(SeelenCommand.SendSystemTrayIconAction, { id: "' +
      icon.sessionId +
      '", action: "LeftClick" })';
  } else if (win?.process?.path) {
    onClick = 'open("' + win.process.path.split("\\").join("/") + '")';
  }

  items.push(
    Button({
      tooltip: app.label,
      blinking: blinking,
      onClick: onClick,
      content: content,
    }),
  );
}

// Nothing to show when no chat app is running: avoid an empty toolbar slot.
return items.length ? items : null;
