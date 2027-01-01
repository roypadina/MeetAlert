<div align="center">

<img src="docs/icon.png" width="128" alt="MeetAlert icon">

# MeetAlert

### Unmissable meeting alerts for your Mac.

Desktop popup + phone push + urgent escalation — so "I didn't see the calendar reminder"
stops being an excuse.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-555555?logo=apple&logoColor=white)](#requirements)
[![Release](https://img.shields.io/github/v/release/roypadina/MeetAlert?logo=github)](https://github.com/roypadina/MeetAlert/releases/latest)
[![Homebrew](https://img.shields.io/badge/Homebrew-cask-FBB040?logo=homebrew&logoColor=white)](#install)
[![Swift](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Website](https://img.shields.io/badge/website-apps.roypadina-2F62E6)](https://apps.roypadina.synology.me/apps/meetalert/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg?logo=opensourceinitiative&logoColor=white)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg?logo=github)](CONTRIBUTING.md)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-support-F16061?logo=ko-fi&logoColor=white)](https://ko-fi.com/roypadina)

<br>

<img src="docs/demo.gif" alt="MeetAlert in action: the menu bar shows the next meeting, its menu lists today's meetings, and an alert panel stays on screen until you Join, snooze or dismiss, or the meeting ends." width="720">

<br>

```bash
brew install --cask roypadina/tap/meetalert
```

![MeetAlert alert in the Island style, open: a live countdown, the event title, its calendar, and Join / Snooze / Dismiss / Ignore buttons](docs/screenshots/popup.png)

</div>

---

## Table of Contents

- [Features](#features)
- [Install](#install)
- [Requirements](#requirements)
- [Screenshots](#screenshots)
- [ntfy setup](#ntfy-setup)
  - [Why not ntfy's insistent ring?](#why-not-ntfys-insistent-ring)
- [How it works](#how-it-works)
- [Configuration](#configuration)
- [Filtering / ignoring events](#filtering--ignoring-events)
- [New events](#new-events)
- [Joining a meeting](#joining-a-meeting)
- [Morning agenda](#morning-agenda)
- [Testing](#testing)
- [Google Calendar (and any other calendar)](#google-calendar-and-any-other-calendar)
- [Privacy](#privacy)
- [Support](#support)
- [License](#license)

## Features

- **Multiple alerts per meeting** at whatever offsets you configure — minutes before, at start, or after (a late nag) — not just one.
- **Desktop popup** that stays on screen until you act on it or the meeting ends (Auto-dismiss in Settings: meeting end, minutes after start, or Never) — no silently missed alert — shown on whichever display your mouse is on.
- **Notification History** (⌘Y) shows what happened to meeting alerts, new-event questions and update notices. Open an entry to use actions that are still available.
- **Three alert styles, one per moment** — **Island**, **Capsule** and **Hairline**. By default an alert starts as a small Island at the top of the screen, opens as a Capsule when the meeting starts and becomes a Hairline if it goes unanswered. **Settings → Alert Style** picks the style for each of those moments, with Preview and Restore Defaults.
- **Live countdown that changes colour as it gets close** — ticking minutes, then seconds, then how late you are, in teal → amber → red, plus a pulsing bell or glow once escalation has pinged your phone. State is always spelled out in words and icons too, never colour alone.
- **A colour per calendar** — each alert shows its calendar's name and colour dot, starting from the colour macOS already uses in Calendar.app and overridable per calendar in Settings → Calendars.
- **Never grabs your keyboard** — the popup has no keyboard shortcuts and never steals focus from the app you're typing in, so typing can't act on an alert by accident. For the keyboard, the menu bar menu's **Current Alert** section has Join, Snooze 5 Minutes and Dismiss.
- **One-tap Join** — a prominent Join button (and a matching push action) opens the Zoom/Meet/Teams/Webex/Whereby link straight from the alert, and every upcoming meeting with a link is joinable from the menu bar too.
- **Phone push via [ntfy](https://ntfy.sh)** at the same moment, with tappable **ACK**, **Join**, and **Snooze 5m** actions.
- **Away-aware escalation** — idle past a threshold or screen-locked, and the first push already goes out at urgent priority instead of waiting on a grace window nobody at the desk would see. *Urgent even at the Mac* does the same while you're at the desk.
- **Repeating urgent escalation** — up to `escalationRepeats` re-pushes (3 by default, never past 15 minutes after the meeting starts) until you ack or snooze, not just one.
- **Morning agenda push** — an optional daily rundown of today's meetings and your largest free gap.
- Reads **every calendar macOS syncs** — Google, iCloud, Exchange, CalDAV — with zero API setup, and skips meetings you've declined. See [below](#google-calendar-and-any-other-calendar).
- **Travel-lead alerts** for meetings with a physical address — one extra early alert to account for getting there. It sends one high-priority push and never rings: no urgent, no escalation, as long as a later alert follows it. Plain "Google Meet" and "Google Meet (instructions in description)" location labels don't trigger travel alerts; physical locations still do, even when the event also has a video-call link.
- Per-calendar checklist, all-day filtering, and keyword-based ignore list.
- **Asks about new events** (off by default) — when an event is new in your calendar, a small pop-up asks: Alert or Ignore. Or your own Claude or Codex decides by rules you write, and the pop-up tells you what it chose. See [New events](#new-events).
- Menu-bar countdown to your next meeting (or time left in the one you're in), with the icon itself carrying the state — plain calendar when nothing's close, a clock inside 2 hours, a badged clock inside 3 minutes, a filled clock while a meeting runs, a warning triangle if something needs attention. Short on space? **Settings → Menu Bar** trims the text to the time only, or to a minimal countdown (`12m`, `1h`) — with one choice for the built-in display alone and another for when an external display is connected. Opens at login if you choose, and re-scans immediately on wake. A **Current Alert** section in the menu has Join / Snooze / Dismiss, VoiceOver announces each alert, and `meetalert://settings|snooze|dismiss` is there for Shortcuts and Raycast.
- Signed with my own certificate, not notarized by Apple. Network calls: the ntfy push you configure, the update check, one anonymous usage report a day (you can turn it off; see [Privacy](#privacy)), and a bug report or feature request when you send one. If you let an agent decide about new events, that tool talks to its own company (see [Privacy](#privacy)). Update checks download the public release feed from GitHub.

## Install

### Homebrew

```bash
brew install --cask roypadina/tap/meetalert
```

## Requirements

macOS 14 Sonoma or later · Apple Silicon and Intel (universal binary)

### First launch

MeetAlert is signed with my own certificate, not notarized by Apple. If macOS blocks it, open **System Settings →
Privacy & Security**, scroll down and click **Open Anyway** next to MeetAlert (right-click → Open
no longer works on macOS 15+). Or clear quarantine once:

```bash
xattr -dr com.apple.quarantine /Applications/MeetAlert.app
```

On first launch macOS will prompt for **Calendar** access — MeetAlert can't see your meetings
without it. A **Welcome** window then offers to **open MeetAlert at login** (you can change it
any time in Settings → Alerts, or in **System Settings → General → Login Items & Extensions**);
MeetAlert never adds itself silently. Reopen the Welcome window any time from **Welcome Guide…** in the
status menu. **MeetAlert Guide** in the same menu is a short illustrated tour (alerts, alert styles,
phone, menu bar, calendars), and **What's New in MeetAlert** shows changes since the last version you saw. See the
[Installation wiki page](https://github.com/roypadina/MeetAlert/wiki/Installation).

### Updating

In **Settings → Alerts → Updates**, choose when a pop-up tells you about a new version: **When it is out**, **Once a week** or **Never**. A new version always shows in Settings and the menu. Turn off **Check for new versions every day** to stop the checks. **Check for Updates…** checks now. An in-app update needs no `xattr` step and keeps the Calendar grant. Homebrew users can also run `brew upgrade --cask meetalert`.

### Build from source

```bash
git clone https://github.com/roypadina/MeetAlert.git
cd MeetAlert
./build.sh
open build/MeetAlert.app
```

`build.sh` runs `swift build -c release --arch arm64 --arch x86_64` (universal) and assembles/ad-hoc-signs `build/MeetAlert.app`.
No Xcode project — it's a plain Swift Package executable.

## ntfy setup

**This is the part that makes escalation actually reach your phone — don't skip it.**

1. Install the **ntfy** app: [App Store](https://apps.apple.com/app/ntfy/id1625396347) (iOS) or
   [Play Store](https://play.google.com/store/apps/details?id=io.heckel.ntfy) (Android).
2. Pick a **private, random topic name** — a long random string, e.g. `meetalert-9f3a1c7b2e`.
   A topic name is effectively a password: on the public `ntfy.sh` server, anyone who knows the
   name can publish to it or read it. Don't use anything guessable.
3. In the ntfy app, **subscribe** to that topic (and leave the server as `ntfy.sh`, unless
   you're [self-hosting](https://docs.ntfy.sh/install/)).
4. Put the same **topic** (and server, if not `ntfy.sh`) into MeetAlert: menu bar icon →
   **Settings…** → **ntfy** section, or edit `~/.config/meetalert/config.json` directly.
   > `ntfyTopic` is **empty by default** — phone push, and escalation with it, stays completely
   > off until you set one. This step is required for anything beyond the desktop popup.
5. In the ntfy app, make sure **urgent (priority 5)** notifications are set up to bypass
   silence/Do Not Disturb — that's the whole point of the escalation. The exact steps differ
   between Android and iOS and are more fiddly than you'd hope; see the
   [ntfy Setup wiki page](https://github.com/roypadina/MeetAlert/wiki/ntfy-Setup) for the
   per-platform walkthrough (short version: Android needs a per-channel "override Do Not
   Disturb" toggle; iOS's Focus-mode bypass is a known ntfy limitation, so also allow the ntfy
   app explicitly under Focus mode settings as a backstop).
6. On Android, leave **Settings → Notifications → "Keep alerting for highest priority"** *off*
   (that's the default) and let MeetAlert do the repeating instead — see
   [Why not ntfy's insistent ring?](#why-not-ntfys-insistent-ring) below. If you turn it on
   anyway, tapping **ACK** will not silence it.

Self-hosted ntfy servers work the same way — just set `ntfyServer` to your own instance. If it
requires a login, paste an ntfy **access token** in Settings → ntfy (stored in the macOS Keychain,
sent only to that server, including inside the ACK / Snooze buttons); an optional **fallback topic
URL** gets the alert (without buttons) if the main server is unreachable. Details in the
[ntfy Setup wiki page](https://github.com/roypadina/MeetAlert/wiki/ntfy-Setup). **Keep
message caching enabled on the server** (the default) — with `cache-duration: 0`, there's no
message history left to poll, so MeetAlert can never see an ACK/snooze reply and escalates the
full `escalationRepeats` times regardless of whether you actually acked.

### Why not ntfy's insistent ring?

The ntfy Android app has a **"Keep alerting for highest priority"** setting (off by default) that
loops an alarm sound for every priority-5 notification until it's stopped. It sounds like exactly
what MeetAlert wants. It isn't — **tapping ACK cannot stop it.**

In the app, that loop is one shared `MediaPlayer`, and only two things ever stop it:

- swiping the notification away (its *delete intent*), or
- opening the topic's detail screen in the app.

An action button with `clear: true` — which is what MeetAlert's **ACK** and **Snooze 5m** are —
cancels the notification *programmatically*. A programmatic cancel does not fire the delete
intent, so the loop keeps playing over a notification that is already gone and already marked
read. Same for a `view` action with `clear: true`. There is no publish-side way to stop it either:
nothing you can send to the topic silences a ring that's already started.

The result, if you enable it: ACK reaches MeetAlert and stops the escalation correctly, and the
phone keeps ringing anyway until you separately swipe the (vanished) notification or open the
topic. Swiping *first* doesn't help — ntfy has no dismiss callback, so a swipe tells MeetAlert
nothing, isn't an ack, and the next escalation re-push starts the ring again.

So leave that setting off and let MeetAlert own the repetition: set a short `escalationSeconds`
and a higher `escalationRepeats` (e.g. `45` and `8` ≈ six minutes of pings). Every ping is a
normal priority-5 notification you can silence, and a single **ACK** genuinely ends all of them.

## The popup

One instrument: a live countdown, and a colour that changes with urgency rather than decoration.

| State | When | Colour | Countdown |
|---|---|---|---|
| Starting in | more than 60 s to go | teal | minutes (`3` / `min`) |
| Starting in | 60 s or less | amber | seconds (`35` / `sec`) |
| Started | at or after the start | red | `now`, then `+2` / `min late` |
| Not acknowledged — phone alerted | escalation has pushed to your phone | red | unchanged; a bell replaces the meeting and state icons |

### Alert styles

| Style | Look | Default for |
|---|---|---|
| **Island** | a small tab under the menu bar (title, countdown, Join) that opens downward into the full alert | before the meeting |
| **Capsule** | a rounded card with the state, title, countdown and Join, opening into the full row of actions | after it starts |
| **Hairline** | a plain card with a bigger countdown, always open | when unanswered |

Island and Capsule open when you point at them or click them, in the last minute, once the meeting
has started and once escalation has pinged your phone, so hover is never the only way in. Each
style shows escalation its own way: Island glows, Capsule's bell pulses, Hairline sweeps a line
across its top edge.

**Settings → Alert Style** has one row per moment (**Before the meeting**, **After it starts**,
**When unanswered**), each with a style picker and **Preview**; **Restore Defaults** brings back
Island → Capsule → Hairline. An alert switches style in place when its moment changes, but never
while your pointer is on it or it has keyboard focus — it waits until you move away, so a button
never jumps out from under a click.

Urgency is never colour alone — the state word, the icon and the countdown's unit all change
together, so it survives colour-blindness, Increase Contrast (stronger colours, a heavier
edge and an outline on every button except the filled one) and Reduce Motion (the pulses and slides drop to
fades or nothing).

Each meeting occurrence has at most one visible popup. A newer scheduled reminder replaces its
earlier reminder and retires the older escalation and snooze. Different meetings can still appear
at the same time: two or more alerts arrive as **one group** at the top centre of the screen, with a
header (**3 meetings**) and one row per meeting, newest first (at most five, then **+N more**). Each
row shows the meeting's title, its state and time, **Join** when there is a link, and a ✕ to dismiss it.
Click a row to open it in place with the rest of its actions; the group grows downward and nothing
else moves. Drag the group to move it. A meeting that has started or gone
unanswered is always open. **Settings → Alert Style → Alerts in a group** picks **Click to expand**
(the default) or **Always expanded**. The header has **Dismiss All** (it clears every row, also those under **+N more**), and every row has its own ✕ that works without opening the row. A single alert keeps its own style.

The row of actions is **Join** (the one filled button; Hairline says **Join <provider>**), **Snooze 5 Min**,
**Dismiss**, **Ignore**/**Ignore Series**, and **More ▾** holding the two
remaining snoozes. With no meeting link, Dismiss becomes the filled button — there's always
exactly one.

## How it works

| When | What happens |
|---|---|
| Each offset in `alertMinutesBefore` (before, at, or after start), plus one `travelLeadMinutes` offset for meetings with a physical address and one `headsUpMinutes` offset when the Heads-up alert is on | Desktop popup appears on whichever screen your mouse is on, **and** an ntfy push goes out with **ACK**, **Join <provider>** (if there's a meeting link), and **Snooze 5m** actions. Tapping the push body itself opens the meeting link. |
| You're away from the Mac (idle past `awayIdleSeconds`, or the screen is locked) | That first push skips the high-priority grace window and goes straight out at **urgent** priority — nobody's at the desk to see the popup anyway. Same at the desk when `urgentAtDesk` is on. Same for alerts at or past `urgentMinutesBefore`. Not for the travel-lead or heads-up alert, which stay high. |
| Several offsets of the same meeting come due in one scan (e.g. the event synced in late) | They collapse into **one** alert — the latest due one — instead of stacking popups. |
| Anything up to escalation | Clicking **Dismiss**, **Join**, **Snooze 5 Min**, **Ignore**/**Ignore Series**, or a snooze under **More** on the popup — or tapping **ACK** on the push — counts as acknowledged; escalation stops. Tapping **Snooze 5m** on the push snoozes it (clamped to the meeting's start) and also stops escalation. Tapping **ACK** or **Snooze 5m** on the push also clears that notification from the phone and marks it read — but it does **not** stop ntfy's insistent ring if you enabled that; see [Why not ntfy's insistent ring?](#why-not-ntfys-insistent-ring). Tapping **Join** on the *push* only opens the meeting — it does **not** ack (that action never reports back to MeetAlert); the desktop popup's Join button does both. |
| **Dismiss**/**ACK**/**Join** on any of a meeting's alerts | That whole meeting occurrence is done: every remaining offset (including a not-yet-fired travel-lead or at-start alert) is suppressed, and any pending snooze for it is dropped. The heads-up alert is the exception: dismissing or ACKing it skips the other before-start alerts, but the at-start alert still comes on the Mac and phone, and never rings. **Join** always ends the occurrence, from the heads-up alert too, and so does **Join** on a meeting in the menu's upcoming list, even before any alert fired (the next occurrence of a recurring meeting still alerts). Snoozing, by contrast, only quiets that one alert until the snooze comes due. Answered on the Mac (Dismiss, Join or Snooze) within 30 s of an urgent push, MeetAlert also posts a silent `meetack <token>` (`meetsnooze <token>` for a snooze) to the topic, the same text the phone's buttons post, so a phone automation that rings on urgent pushes can stop on it. |
| `escalationSeconds` after an unacked alert, repeating | The push resends at **urgent** priority (`rotating_light` tag, titled *Not acknowledged* and numbered *Alert n of N*) and the desktop popup switches to a pulsing **Not acknowledged — phone alerted** state — up to `escalationRepeats` times (**3** by default), and never past **15 minutes** after the meeting's start. If an alert itself first fires later than that (e.g. a very late offset), there's no escalation window left at all — just the one initial push. The travel-lead and heads-up alerts never escalate when a later alert follows them; that later alert does. |
| Up to `lateAlertMinutes` after an offset's scheduled time | MeetAlert still fires that alert even if it only *saw* the event this late — covers sync lag between Google/Exchange and macOS's local calendar cache. |
| Once a day, at or after `agendaTime` (if set) | A single ntfy push (default priority, no actions) summarizes today's meetings and your largest free gap. |

Each offset of a meeting occurrence alerts once (tracked in `state.json`); a snooze that comes
back due re-shows the popup without re-sending a push or re-arming escalation. MeetAlert also
rescans immediately on system wake, not just every 30 seconds.

Unanswered alerts auto-dismiss at the scheduled meeting end by default. In **Settings → Alerts →
Auto-dismiss**, choose a custom number of minutes after the meeting starts, or **Never** to keep
alerts open until you act. Auto-dismiss also cancels remaining reminders and snoozes for that
occurrence. It runs on the next calendar check (normally every 30 seconds, and on wake); settings
changes apply to alerts already open. A refreshed meeting end is used when available. An alert is
never closed before 5 minutes after the last alert time, so zero-length events and late alerts still show.

## Configuration

Everything lives in `~/.config/meetalert/config.json`, written with defaults on first launch,
and re-read every 30 seconds — so a hand edit (or a Settings-window change) applies without
restarting the app. Menu bar icon → **Settings…** gives you a native GUI for all of this except
raw file editing.

| Field | Default | Meaning |
|---|---|---|
| `alertMinutesBefore` | `[3, 0]` | Minutes before start to fire an alert — one entry per alert. `0` = at start, negative = that many minutes *after* start (a late alert). Deduplicated and sorted (descending) on load. |
| `autoDismiss` | `"meetingEnd"` | Close unanswered alerts at the scheduled end. `"afterStart"` uses the custom timeout below; `"never"` keeps alerts open until you act. Expiry cancels remaining reminders and snoozes for that occurrence, but does not clear already-delivered phone notifications. |
| `autoDismissMinutes` | `15` | For `"afterStart"`, minutes after the meeting starts (1–1440). Snoozing and later alert offsets do not restart this timeout. Never earlier than 5 minutes after the last alert time. |
| `lateAlertMinutes` | `10` | Still fire a missed alert up to this many minutes *after* its scheduled time (sync-lag cushion). |
| `escalationSeconds` | `120` | Seconds between each escalation re-push (never past 15 minutes after the meeting's start). |
| `escalationRepeats` | `3` | How many urgent re-pushes before MeetAlert gives up. Raise it (with a shorter `escalationSeconds`) to replace ntfy's insistent ring with repetition MeetAlert controls — an ACK stops these, insistent can't be stopped. |
| `awayIdleSeconds` | `120` | Idle time (or an immediate screen lock) before MeetAlert treats you as away and sends the first push at urgent priority instead of high. |
| `urgentAtDesk` | `false` | `true` = each regular alert's first phone push is urgent even when you're at the Mac (normally only when away). |
| `urgentMinutesBefore` | `null` | Alerts at this many minutes before the start or later (`0` = the at-start alert) go out urgent even at the Mac. `null` = off. Settings → Alerts → *Urgent near the start*. |
| `travelLeadMinutes` | `30` | Extra early alert for meetings with a physical (non-video-call) location. Sends one high-priority (non-urgent) phone push; it never goes urgent or escalates while a later alert follows it. |
| `headsUpMinutes` | `null` | Extra early alert for every meeting, this many minutes before the start (Settings → Alerts → *Heads-up alert*). Like the travel lead: one high-priority (non-urgent) phone push, never urgent or escalated while a later alert follows; dismissing it skips the other early alerts and keeps the at-start alert, which then never rings. On the same minute as one of your alert times it is that regular alert; with no at-start alert configured, answering it ends the meeting's alerts. `null` = off. |
| `agendaTime` | `null` | Minutes since midnight (local time) to push today's agenda — e.g. `619` = 10:19; use the Settings time picker instead of computing this by hand. `null` = off. A legacy `agendaHour` value migrates automatically. |
| `ignoreAllDay` | `true` | Skip all-day events entirely. |
| `ignoreKeywords` | `[]` | Case-insensitive substrings — any event title containing one is skipped. |
| `ntfyServer` | `"https://ntfy.sh"` | Base URL of your ntfy server. |
| `ntfyTopic` | `""` (empty) | Your private ntfy topic. **Empty means phone push is off** — desktop popups still work, nothing goes to your phone. See [ntfy setup](#ntfy-setup). |
| `calendarColors` | `{}` | Per-calendar colour override for the popup's calendar dot, as `calendarIdentifier` → `"#RRGGBB"`. Anything missing (or an unparseable value) falls back to that calendar's own macOS colour. Set it from Settings → Calendars rather than by hand. |
| `alertStyles` | `{}` | Alert style per moment: keys `upcoming`, `started`, `unanswered`; values `island`, `capsule`, `hairline` — e.g. `{"upcoming": "hairline"}`. A missing or unknown entry uses the default ladder (Island → Capsule → Hairline). Set it from Settings → Alert Style. |
| `groupAlwaysExpanded` | `false` | Two or more alerts at once show as one group. `false` = a row opens when you click it, `true` = every row is open. Started and unanswered meetings are always open. Set it from Settings → Alert Style → Alerts in a group. |
| `askAboutNewEvents` | `false` | Ask Alert or Ignore for every event that is new in the calendar. See [New events](#new-events). |
| `agentDecides` | `false` | Let your own agent tool answer that instead. Needs `askAboutNewEvents`. |
| `agentTool` | `"claude"` | `"claude"` or `"codex"`. |
| `agentPath` | `""` | Where that command is. Empty = the usual places (`~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and a few more). |
| `agentRules` | a short default | Your rules for the agent, in your own words. |
| `menuBarModeBuiltIn` | `"full"` | Menu bar text when only the built-in display is active: `"full"` = time and title (`in 12m · Standup`), `"timeOnly"` = `in 12m`, `"minimal"` = icon plus `12m` / `1h` (whole hours from 60 minutes). Warnings always show their text. |
| `menuBarModeExternal` | `"full"` | Same choices, used whenever any external display is connected (including mirroring and clamshell; a Mac without a built-in display always uses this one). macOS draws one item on every display, so it applies to the built-in screen too while a monitor is plugged in. |
| `calendarIds` | `null` | `null` = every calendar. `[]` (untick every calendar in Settings) = watch **nothing**, on purpose — menu bar shows "no calendars selected". A non-empty list that matches zero live calendars (e.g. an account was re-added and identifiers rotated) is treated as **stale**, not deliberate: MeetAlert falls back to every calendar and shows a ⚠︎ warning instead of going silently dead. |

Declined invites are always skipped — there's no config knob for it.

`state.json` in the same folder tracks which occurrences already alerted (`alertedKeys`, pruned
after 24h) and which are permanently ignored (`ignoredKeys`) — see the
[Configuration wiki page](https://github.com/roypadina/MeetAlert/wiki/Configuration) for the
exact key format if you ever need to hand-edit it (e.g. to un-ignore something).

## Filtering / ignoring events

- **All-day events** — skipped by default (`ignoreAllDay`).
- **Keywords** — add comma-separated substrings (Settings → Ignore, or `ignoreKeywords`) to
  skip any event whose title matches, e.g. `focus time, lunch`.
- **Whole calendars** — untick a calendar in Settings → Calendars to stop watching it entirely.
- **Ignore forever** — the popup/menu ignore button. On a **recurring** meeting it ignores the
  **whole series** (the button says "Ignore series"); on a one-off it ignores that occurrence.
  Ignoring also closes its open alerts and cancels pending snoozes and escalations, across all
  occurrences when ignoring a series.
- **Pre-ignore** — Settings → **Ignore** lists the next 7 days of meetings with per-row Ignore
  buttons (recurring ones offer "This time only" / "Whole series"), plus everything currently
  ignored with one-click un-ignore. Ignored meetings are excluded everywhere — alerts, menu bar,
  and the morning agenda.
- **Declined invites** — always skipped, no config needed.

## New events

Off by default. **Settings → Ignore → Ask about new events** shows a small pop-up when an event is new in your calendar,
with **Alert**, **Ignore**, and **Snooze**. Drag a meeting or new-event pop-up to move it.
Choose **Snooze** to see the new-event pop-up again in 15 minutes, 1 hour, or 4 hours if the event still needs an answer or has an unread decision.

<img src="docs/screenshots/new-events.png" width="560" alt="Two MeetAlert pop-ups: a new Design review asks Alert or Ignore, and Focus time was ignored by the agent, with the reason and an Alert Instead button.">

- **No answer means it alerts as usual.** The pop-up never takes the keyboard, waits while you type, are on a call or have
  an alert open, and is also in the menu under **New Events**.
- **An Ignore is for that event in that calendar.** It stays with the event when that is moved to another time or renamed. The
  same event in a second calendar is silent with it only while both are alike; moved to another calendar, or if you are
  invited to it later, it alerts.
- **Only new events.** Moved, renamed or re-synced events never ask, and neither does anything that was there when you
  turned it on or added a calendar. A repeating meeting asks once, for the whole series. An event your filters skip never
  asks, and one that starts within minutes just alerts.
- **Many at once** come as one group, five at a time.

**Let an agent decide** uses the `claude` (Haiku) or `codex` command line tool that you already have, on your own plan. You
write the rules in your own words, and the pop-up tells you what it decided and why; one click turns it around, there or
later under **Recent Decisions**.

<img src="docs/screenshots/settings-new-events.png" width="600" alt="MeetAlert Settings, Ignore, New Events: Ask about new events and Let an agent decide are on, with the agent, your rules and the recent decisions.">

- It runs without tools, plug-ins, project files or a saved session, at most 20 times a day, several new events in one call.
- What it ignores still alerts until the pop-up has shown you the decision. The pop-up waits until you are at your Mac, and its
  time runs only while you are there. If the event is about to start before that, it alerts.
- If an event it ignored gets another title, guests, a video link or a place, that decision ends and the event alerts.
  In a series only the changed one does.
- If it isn't sure, fails, isn't signed in or takes longer than a minute, you are asked. A failure never ignores an event.
- MeetAlert checks first that the tool is signed in with a plan. With an API key it makes no call and asks you instead. A call that counts as paid extra use pauses the agent until your plan's limit resets.
- If MeetAlert doesn't find the command, enter its location in Settings. What is sent: see [Privacy](#privacy).

## Joining a meeting

If MeetAlert finds a Zoom, Google Meet, Microsoft Teams, Webex, Whereby, GoToMeeting, Jitsi,
Chime, BlueJeans, or RingCentral link in the event's URL, location, or notes (checked in that
order), the desktop popup, the ntfy push, and the menu bar all get a **Join** action — but they
behave slightly differently. On the **desktop popup**, Join opens the link *and* acks in one
step, same as Dismiss. On the **phone push**, Join only opens the link — it can't ack, since
that kind of action never reports back to MeetAlert; use the **ACK** button on the push if you
want to ack from your phone. In the **menu bar**, any upcoming meeting with a link is a
clickable Join row — clicking it only opens the link, so the alerts for that meeting still
fire as scheduled.

## Morning agenda

- **Morning agenda** (`agendaTime`, off by default) — pick a time (to the minute) in Settings →
  Phone and MeetAlert pushes a single ntfy summary once a day: how many meetings, the first one,
  up to 6 upcoming, and your largest free gap before 7pm.

## Testing

Set `MEETALERT_TEST=1` to run a fully headless self-test: no calendar access is requested (no
TCC prompt, no EventKit touched at all), and 10 seconds after launch it fires a synthetic
`[TEST] MeetAlert pipeline` meeting 3 minutes out, with the escalation window forced to 20
seconds. State transitions print to stdout so you can watch the whole pipeline:

```bash
MEETALERT_TEST=1 build/MeetAlert.app/Contents/MacOS/MeetAlert
# fired a1b2c3d4
# acked a1b2c3d4      (if you click a button in the popup, or ACK the push)
# escalated a1b2c3d4  (if nothing acks it within 20s)
```

The token is a short hash of the alert's own key (meeting + offset), not a timestamp — it's just
an opaque id shared between the "fired"/"acked"/"escalated" lines for the same alert.

Run the executable inside the built `.app` directly (not `.build/release/MeetAlert`, and not
via `open`) so the bundle's `Info.plist`/`LSUIElement` context is intact and stdout stays
attached to your terminal.

Test mode forces a few things for determinism: you're always treated as "present" (never away),
the escalation loop caps at a single urgent resend instead of `escalationRepeats`, and the morning-agenda push
is skipped entirely.

## Google Calendar (and any other calendar)

MeetAlert doesn't talk to any calendar API — it reads whatever macOS's own EventKit already
has, which is every calendar synced through **System Settings → Internet Accounts**: Google,
iCloud, Exchange, CalDAV, whatever. Zero setup on MeetAlert's side.

The tradeoff is that you're at the mercy of macOS's own sync interval for that account. If
last-minute meetings are showing up late, open Calendar.app → Settings → General and set
**"Refresh calendars"** to **Every minute**. `lateAlertMinutes` exists specifically to cushion
whatever lag remains.

## Screenshots

| Alerts settings | Phone settings |
|---|---|
| ![Settings: alert times and escalation timing](docs/screenshots/settings-alerts.png) | ![Settings: ntfy server, topic and morning agenda](docs/screenshots/settings-phone.png) |

## Feature requests and contributions

The quickest way is from the app: **Report a Bug…** or **Request a Feature…** in the MeetAlert menu. No GitHub account needed; your report becomes a public GitHub issue, so leave out anything private.

Or on GitHub: have an idea for MeetAlert? [Request a feature](https://github.com/roypadina/MeetAlert/issues/new?template=feature_request.yml) and say what you're trying to do; that matters more than the exact feature. Found a bug? [Report it](https://github.com/roypadina/MeetAlert/issues/new?template=bug_report.yml).

Code is welcome too: small, focused pull requests, and an issue first for anything bigger. See [CONTRIBUTING.md](CONTRIBUTING.md).

Tipped on [Ko-fi](https://ko-fi.com/roypadina)? Add your Ko-fi name to the request and it goes to the front of my queue. It's a thank-you, not a purchase: no promise on what ships or when.

## Privacy

**Notification History** stays on this Mac in `~/.config/meetalert/notices.jsonl`. It keeps titles, times, video providers and notification actions. It does not keep the meeting's link, address, notes, guests or calendar name, an agent's reason or phone credentials; a title is kept as it is. Neither the history nor its retention setting is sent in the usage report. Clear it from Notification History or change the default seven days in Settings → Alerts.

**Usage data (on by default).** Once a day MeetAlert sends one anonymous report, so I can see which versions and features are used and what to fix next. The report never holds your meetings, calendars, ntfy topic or anything that identifies you. It holds:

- a random ID made on your Mac (not tied to you, your Mac or your Apple ID), the day, the app version and build, the macOS major version (for example 27), Apple Silicon or Intel, and your language;
- how long ago MeetAlert was installed, in ranges (0, 1, 2–7, 8–30, 31–90, 91+ days);
- which of my other apps are installed on this Mac: only their names, checked against a fixed list of my apps (for example MeetAlert or PullPing);
- how MeetAlert was installed (Homebrew, downloaded into Applications, or elsewhere; found from Homebrew's folder names and links, no file is read) and your update choice, whether automatic installation is on, and whether you skipped a version;
- which features are on: booleans, choices and count ranges (0, 1–2, 3–5, 6–10, 11+), such as phone push on/off, how many ignore keywords, the alert style per case, the menu-bar mode, which alert times are set (at start, early) and whether each timing setting is the default or changed ([the full list](Sources/MeetAlert/Store.swift), `usageSettings()`);
- counts since the last report: launches, launches after a run that did not quit normally (a crash, force quit or power loss), Settings, the Guide and What's New opened by you, alerts shown, answered and snoozed on Mac or phone, auto-dismissed, phone pushes, escalations and failures, and which button you chose on the feedback and Ko-fi cards.

The complete list of fields is one function: `UsageData.report` in [UsageData.swift](Sources/MeetAlert/UsageData.swift). The report goes through a small relay I run on Cloudflare, which stores it (without your IP address) and forwards it to [TelemetryDeck](https://telemetrydeck.com) (EU-hosted, built for privacy). Neither stores your IP address. The first report waits at least 24 hours after you install or update to a version that has the switch.

**Turn it off:** The Welcome window, Settings → Alerts → Usage Data, or `defaults write com.roy.meetalert usageDataEnabled -bool false`. Off deletes the random ID and any counts not yet sent, and nothing more is sent.

**An agent for new events (off by default).** If you turn on Settings → Ignore → Let an agent decide, MeetAlert runs the `claude` or `codex` command that is already on your Mac, signed in with your own plan. That tool sends the following to its company (Anthropic for Claude, OpenAI for Codex) for each new event: the title, start and length, whether it is all day or repeats, the calendar's name, the number of guests, whether it has a video link or a location (yes or no), and whether you are busy, free, tentative or out of office. Your rules go with it (up to 2,000 characters). The event's notes, guests, address and links are never sent, unless its title itself says them. Events your filters already skip aren't sent either. What was decided stays on this Mac, in `~/.config/meetalert/new-events.json`. The usage report says only whether these two switches are on and which tool is picked, nothing about events, rules or decisions.

**Bug reports and feature requests** you send from the app go through the same relay and become public GitHub issues. They hold what you type, the app and Mac details shown under the checkbox (app and macOS version, Apple Silicon or Intel, calendar access, phone push on/off; ticked by default, untick to leave them out) and, only if you tick it, the recent app log with your ntfy topic hidden. Source builds (without the release relay) open GitHub in your browser instead and send nothing.

## More Mac apps by Roy

Free, open-source Mac menu-bar apps and terminal tools, all on one site: **[apps.roypadina.synology.me](https://apps.roypadina.synology.me/)**.

- [NtfyBar](https://apps.roypadina.synology.me/apps/ntfybar/) — ntfy notifications on your Mac: popups that stay, rules, commands, plugins.
- [Obsidian Vault Git Watcher](https://apps.roypadina.synology.me/apps/obsidian-vault-git-watcher/) — Never leave a vault uncommitted again.
- [Window Organizer](https://apps.roypadina.synology.me/apps/window-organizer/) — Clear the desk in one keystroke.
- [LanGuard](https://apps.roypadina.synology.me/apps/languard/) — Wi-Fi off when you're wired. Back on when you're not.
- [PullPing](https://apps.roypadina.synology.me/apps/pullping/) — Know when your pull requests need you, across every GitHub account.

## Support

If MeetAlert saves you from walking into a meeting 10 minutes late, you can support its development — it's optional and always appreciated.

Once in a while, MeetAlert asks too. A small receipt card shows up two minutes after a meeting ends. It only appears after the app has caught more than 32 meetings for you, and at most 3 times a year. "Ask me in 2 weeks" snoozes it, and "Nope, don't ask again" keeps it away until the next major version. It waits until you're settled: not typing, no menu open, not on a call, no alert or snooze still pending, and not right after the Mac wakes; if that takes more than 30 minutes, it skips this meeting. Left unanswered for 5 minutes (2 if you walk away), or when a call, the next meeting alert or sleep comes first, it closes and counts as a snooze. It never shows during a meeting and never takes keyboard focus.

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/roypadina)

A ⭐ on the repo helps just as much.

## License

[MIT](LICENSE) © 2026 Roy Padina
