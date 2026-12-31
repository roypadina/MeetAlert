# Changelog

All notable changes to MeetAlert are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.23.0] - 2026-12-31

### Added
- Choose when a pop-up tells you about a new version: when it is out, once a week or never. The menu and Settings always show it, with the changes of every version you missed.
- See the news of every release you missed together in What’s New.
- Drag meeting and new-event pop-ups. Snooze a new-event pop-up for 15 minutes, 1 hour, or 4 hours.
- **MeetAlert can ask about new events.** Turn on Settings → Ignore → Ask about new events, and a small pop-up asks about each event that is new in your calendar: Alert or Ignore. No answer means it alerts as usual. A repeating meeting asks once, many new events come as one group, and moved or renamed events never ask.
- **Or let your own agent decide.** With Let an agent decide, the Claude or Codex command line tool on your Mac answers by rules you write, and the pop-up tells you what it chose and why. One click turns it around, and nothing is silent before you have seen it there. If it isn't sure or can't answer, you are asked. Settings says exactly what is sent. Both are off until you turn them on.

## [1.22.2] - 2026-12-30

### Added
- The Welcome window includes the switch to share anonymous usage data.

### Fixed
- A bug report or feature request you have typed but not sent is back when you open the window again after a quit, an update or a crash. It is kept only on this Mac.

## [1.22.1] - 2026-12-28

### Fixed
- **Long meeting titles can be read in full.** Grouped meetings show two lines of the title before they cut it, and an opened meeting or a single alert shows all of it. The countdown and Join stay where they are.

## [1.22.0] - 2026-12-27

### Changed
- **A new look for every alert**: a bigger countdown on its own colour (teal, amber in the last minute, red once it starts or goes unanswered), long meeting titles on two lines, and Join on the small Island without opening it. Alert buttons now have tooltips. Styles, settings and timing work as before.
- Settings has its pages in a sidebar. It reopens on the page you left and can be made taller.

## [1.21.1] - 2026-12-25

### Fixed
- Maintenance release: small internal fixes, nothing changes in how you use the app.

## [1.21.0] - 2026-12-22

### Changed
- Joining a meeting from MeetAlert ends its alerts: Join on the alert, in the menu's Current Alert section or on the meeting in the menu's upcoming list. No more alerts, reminders or phone pushes for that meeting; joining from the heads-up alert no longer leaves a quiet at-start alert. Other meetings, and the next occurrence of a recurring one, still alert. Join on the phone push only opens the call (ntfy can't report it back).
- Usage data (when on) also says how the app was installed (Homebrew or download), Sparkle's update settings, launches and whether the last run quit normally, how often Settings, the Guide and What's New are opened, and the timing settings (default or changed). README › Privacy lists every field.

## [1.20.0] - 2026-12-15

### Added
- Settings → Alerts → Timing: "Heads-up alert" (Off / 5, 10, 15, 20 or 30 min before). An extra early alert for every meeting: a pop-up on the Mac and a normal phone push that never rings. Dismiss it and the phone won't ring for that meeting: the other early alerts are skipped and the at-start alert still comes on the Mac and phone, without ringing. Off by default.

### Changed
- The Ko-fi card waits until no alert for the next meeting is due within its 5 minutes, so it never shows inside a heads-up or travel-lead window.

### Fixed
- Tapping ACK on the last "Not acknowledged" phone push now counts: before, the Mac had already stopped listening, so the at-start alert still went off.

## [1.19.0] - 2026-12-14

### Added
- Settings → Alerts → Timing: "Urgent near the start" (Off / At start / 1, 2, 3 or 5 min before). Alerts from that point on go out urgent to the phone even while you're at the Mac, until you answer; earlier alerts stay high. Off by default.

### Changed
- Urgent first pushes are tagged `rotating_light` (🚨), the same tag as the "Not acknowledged" re-push, instead of `loudspeaker` (📢).
- The occasional Ko-fi card now says since when it has counted the meetings it caught ("42 meetings caught since 14 Nov"): counting started with the update that added the card, so the number was never a lifetime total.

## [1.18.0] - 2026-12-14

### Added
- When several alerts arrive as one group, the header has a **Dismiss All** button that clears every alert (also those under "+N more"), and each row has its own ✕ (VoiceOver: "Dismiss <title>") that works without opening the row. Dismissing the last row closes the group.

### Fixed
- Building on Xcode 27 works again: the Liquid Glass icon is compiled from an absolute `AppIcon.icon` path (Xcode 27's `actool` fails on a relative one, which stopped `build.sh`).

## [1.17.1] - 2026-12-13

### Added
- Every pop-up now shows the app's icon and name at its top left, so you can tell which app it comes from.

### Changed
- The daily usage report also says which of my other apps are installed on the same Mac (app names from a fixed list, nothing else), so I can see which apps are used together.

## [1.17.0] - 2026-12-11

### Added
- **Report a Bug…** and **Request a Feature…** in the menu: write it in the app and it becomes a GitHub issue, no GitHub account needed. You choose whether to include the app and Mac details (versions, calendar access, phone push on/off) and the recent app log (your ntfy topic is hidden).
- Now and then, after a meeting ends, a small card asks whether anything is broken or missing. "Don't Ask Again" stops it for good.
- Anonymous usage data, sent once a day (app and macOS version, which features are on, counts such as alerts shown). Turn it off in Settings → Alerts → Usage Data. Details in the README.

### Changed
- The Ko-fi card now says "at most 3× a year for a tip".
- After you send a bug report, the Ko-fi card waits until the next version or 30 days.
- Tipped on Ko-fi? Add your Ko-fi name to a feature request and it goes to the front of the queue.

## [1.16.0] - 2026-12-10

### Changed
- Several alerts at once now arrive as one group; click a row to open it. The group shows "N meetings" and one row per meeting, newest first (at most five, then "+N more"), each with its state, time and Join. It grows downward and never moves anything else; pointing at it changes nothing. Started and unanswered meetings are always open. A single alert keeps its own style and still opens when you point at it.

### Added
- Settings → Alert Style → Alerts in a group: Click to expand (default) or Always expanded.

### Removed
- The pushed-down stack of separate alerts from 1.15.1.

## [1.15.2] - 2026-12-10

### Changed
- What's New after updates is always on; the Settings switch is gone.

## [1.15.1] - 2026-12-10

### Fixed
- With two or more alerts on screen, pointing at a small Island or Capsule opened it on top of the alert below. The alerts below now slide down to make room and slide back when it closes.

## [1.15.0] - 2026-12-09

### Added
- Settings → Alert Style: choose how alerts look before the meeting, after it starts and when unanswered (Island, Capsule or Hairline), with Preview and Restore Defaults.
- The MeetAlert Guide, a short illustrated tour, and What's New after updates: in the menu bar menu and in Settings → Menu Bar.

### Changed
- Alerts use the new styles. By default an alert starts as a small Island at the top of the screen that shows the meeting and opens when you point at it, opens as a Capsule when the meeting starts and becomes a Hairline if it goes unanswered. The old card is gone.
- An alert never changes style while your pointer is on it or you have clicked it, so a button can't move under a click.
- Alerts have no keyboard shortcuts any more, so typing can never act on one. Join, Snooze 5 Minutes and Dismiss are in the menu bar menu.

### Fixed
- Test runs (`MEETALERT_TEST=1`) never post to a real ntfy server.
## [1.14.1] - 2026-12-09

### Added
- Answering an alert on the Mac (Dismiss, Join, Snooze, menu) within 30 seconds of an urgent phone push now also posts a silent `meetack` (or `meetsnooze`) to your topic, the same text the phone's ACK and Snooze buttons post. A phone automation that rings on urgent pushes can stop on it, so answering at the desk silences a phone that is still ringing.

## [1.14.0] - 2026-12-08

### Added
- Settings → Alerts → Timing: "Urgent even at the Mac". When on, each regular alert you haven't answered (on the Mac or the phone) goes out urgent right away, not only when you're away. Off by default.

### Changed
- The travel-lead alert (the extra early one for meetings with an address) no longer rings the phone when a later alert follows it. It sends a high-priority (non-urgent) push and never escalates. An ACK from it still counts. If you don't answer it, your regular alerts (3 minutes before by default) ring and escalate as before.

## [1.13.0] - 2026-12-07

### Changed
- The occasional support card now waits until you're settled: never while you're typing, a menu is open, you're on a call, an alert or snooze is still pending, or the Mac just woke up. If that doesn't happen within 30 minutes of the meeting ending, it skips that meeting.
- An unanswered support card closes by itself after 5 minutes (2 if you walk away), when a call starts or when the Mac sleeps, and counts as "Ask me in 2 weeks".
- The card shows only numbers MeetAlert actually measured: the title is now "N meetings caught" and the placeholder "Sorry, joining now" row is gone.

## [1.12.1] - 2026-12-07

### Fixed
- Settings → Menu Bar: picking Time only or Minimal now sticks. In 1.12.0 the choice snapped back to Time and title right away.

## [1.12.0] - 2026-12-07

### Added
- Menu bar display setting (Settings → Menu Bar): Time and title, Time only, or Minimal (icon plus a short countdown such as 12m or 1h). Set it separately for the built-in display alone and for when an external display is connected — handy on a notched laptop where menu bar space is tight. macOS shows the same item on every display, so the external setting also applies to the built-in screen while a monitor is plugged in. The menu bar switches as soon as a display is connected or disconnected.

## [1.11.0] - 2026-11-18

### Added
- Auto-dismiss setting (Settings → Alerts): close unanswered alerts at the meeting end, a custom number of minutes after the meeting starts, or Never. Expiry also cancels that occurrence's remaining reminders and snoozes, including catch-up after waking. An alert always stays up at least 5 minutes after the last alert time, so zero-length events and late alerts still show. Thanks @drewksparks (#23).

### Changed
- Unanswered alerts now close at the scheduled meeting end by default instead of staying on screen indefinitely. Choose Never in Settings → Alerts → Auto-dismiss to keep the old behavior.
- The support card no longer appears right after a meeting whose alert closed unanswered.

## [1.10.2] - 2026-11-15

### Fixed
- No longer takes focus back from another app you clicked into right after opening a window.

## [1.10.1] - 2026-11-15

### Fixed
- On macOS 14 and later, Settings, About and the Welcome window opened from the menu bar come to the front and stay there, instead of opening behind the app you were using. This also covers Settings opened with meetalert://settings or by opening MeetAlert again.
- Check for Updates… brings the update window to the front.

## [1.10.0] - 2026-11-14

### Added
- Ko-fi support card: two minutes after a meeting MeetAlert alerted you for ends, a small receipt card may ask for a tip. It waits until 7 days after you install or update to 1.10, and until it has caught more than 32 meetings. It asks at most 3 times a year, and never during a meeting, during setup or while you are away. "Ask me in 2 weeks" snoozes it. "Nope, don't ask again" keeps it quiet until the next major version, and for at least 90 days. A card still open when the next meeting alert fires closes and counts as a snooze. The card never takes keyboard focus, and the same three choices are in the menu for keyboard and VoiceOver users. Hold ⌥ in the menu for "Show Support Prompt Now" to preview it (macOS 15 or later).

## [1.9.3] - 2026-11-13

### Fixed
- Saved preferences survive normal app launches: loading Keychain credentials no longer overwrites config.json with defaults before reading it.
- A new reminder for the same meeting occurrence replaces its earlier popup and cancels superseded escalations and snoozes. An expired snooze no longer opens a duplicate beside an already visible reminder. Different meetings still have separate alerts. ACK or Snooze on an earlier phone push for the same occurrence still reaches the current reminder, and Snooze 5m on the 3-minute popup no longer briefly reopens it at the meeting start.

## [1.9.2] - 2026-11-12

### Fixed
- Dismissing or acknowledging a meeting closes all of that occurrence's open alerts and cancels its remaining escalations and snoozes. Ignoring an occurrence or series also clears re-shown snoozed alerts and pending snoozes, including alerts whose escalation has already finished.
- Google Meet location labels, including "Google Meet (instructions in description)", no longer trigger travel-lead alerts or show as in-person meetings. Addresses and room names still qualify for travel alerts, even when the event also has a video-call link.

## [1.9.1] - 2026-11-04

### Added
- **Check for Updates…** (or **Install Update X.Y.Z…** once one is found) in the menu-bar menu.

## [1.9.0] - 2026-11-04

### Added
- Updates from inside the app, with your permission. MeetAlert asks once, on its second launch, whether to check for updates automatically; with your yes it checks once a day (downloading the release feed from GitHub, which sends nothing about you) and asks before installing a new version. Check by hand with **Check for Updates…** in the About window. Updates are signed, keep the Calendar grant, and need no `xattr` step.

## [1.8.0] - 2026-10-30

### Added
- The welcome window now says why MeetAlert exists and shows the app icon, a Ko-fi support box and a wider layout.
- **Welcome Guide…** in the status menu reopens the welcome window.

## [1.7.0] - 2026-10-29

### Added
- A **Welcome window** on first launch: what MeetAlert needs (Calendar access, optional phone push) and an **Open at Login** switch. Open at Login is also a toggle in Settings → Alerts.
- **Current Alert** section in the status menu while an alert is up: Join, Snooze 5 Minutes and Dismiss without needing the popup.
- VoiceOver now announces each alert when its panel appears.
- A "Calendar Access Is Off" row in the status menu with a button to open the right page in System Settings.
- **Undo** for Stop Ignoring in Settings → Ignore.
- `meetalert://` URL scheme for Shortcuts, Raycast and `open`: `meetalert://settings`, `meetalert://snooze` (current alert, 5 minutes) and `meetalert://dismiss`.
- New **Liquid Glass app icon** with Default, Dark, Clear and Tinted looks (macOS 26 and later; earlier macOS keeps the classic icon).
- The popup's keyboard shortcuts are listed in Settings → Alerts, and the popup buttons show them as tooltips.
- A "Phone Push Failed" status-menu row that opens Settings; unparseable alert times are named instead of silently reverted.

### Changed
- Settings is now its own window with toolbar tabs (Alerts, Ignore, Calendars, Phone) that comes to the front and remembers the last tab. Reopening MeetAlert from Finder, Raycast or the Dock opens Settings. The About tab is gone; About stays in the status menu.
- The Dock icon appears while a MeetAlert window is open and disappears again when the last one closes.
- MeetAlert no longer adds itself to Login Items silently; you choose in the Welcome window or Settings → Alerts.
- Status menu: shorter status text, **Settings…** (⌘,) and **Quit MeetAlert** (⌘Q), a "Next Up" header, outline video symbol, menu icons kept on macOS 27, **Edit Config File…**.
- Title-case labels and clearer footers across Settings; the test-push result says what to check.
- Alerts pane height fits its content.

### Fixed
- Accessibility: stronger signal colours with Increase Contrast, a higher-contrast light "calm" blue, the popup's hidden Esc button no longer shows up in VoiceOver, no hover brightening that hid state.
- Uses the current window-activation call, deprecated in macOS 27.

## [1.6.1] - 2026-10-27

### Fixed
- No more keychain password prompts for the ntfy access token and fallback URL after every update. MeetAlert now saves and reads them through macOS's `security` tool, which every version can use without a prompt. If you saw the prompt before, click **Always Allow** once.

## [1.6.0] - 2026-10-25

### Added
- ntfy access token (Settings → ntfy, stored in the macOS Keychain) for password-protected servers: sent as a Bearer token on the publish, the ACK poll and the ACK / Snooze buttons, only to the configured server.
- Optional fallback topic URL (Keychain): if the main publish fails, the alert is posted there without buttons or credentials.
- Pushes carry the `meetalert` tag first and a sender / flow / event / log footer; every send is logged to `~/Library/Logs/MeetAlert.log`.

## [1.5.8] - 2026-10-25

### Changed
- Releases are now signed with a stable identity, so permissions survive future updates. After this one update you may need to re-allow Calendar access (and notifications) once.

## [1.5.7] - 2026-10-23

### Added
- About: request a feature / contribute. Two new buttons in the About window open the feature-request form and CONTRIBUTING.md; Ko-fi supporters' requests go to the front of the queue.

## [1.5.6] - 2026-10-23

### Changed
- Universal build: now runs on Intel Macs (arm64 + x86_64).
- README and wiki polish: install one-liner, Requirements block, macOS 15+ first-launch steps, icon and screenshots.
- Security/Conduct contact is now GitHub private vulnerability reporting instead of an email address.

## [1.5.5] - 2026-10-20

### Fixed
- High idle CPU (20-30%) after the app had shown many alerts: dismissed alert panels were hidden instead of closed, so each one kept redrawing its countdown and pulse in the background.

## [1.5.4] - 2026-10-05

### Fixed
- MeetAlert doing nothing at all in 1.5.2-1.5.3 (no alerts, menu showing "No upcoming meetings") when built with the macOS 27 SDK: the app started one internal store but bound the menu and Settings to another, unstarted one.
- Touching Settings on 1.5.2/1.5.3 could reset `config.json` to defaults; re-check your ntfy topic and calendar selection after upgrading.

## [1.5.3] - 2026-10-03

### Changed
- Custom About window (nothing clipped); compact Settings About tab.

## [1.5.2] - 2026-10-03

### Added
- About tab in Settings; About and Support on Ko-fi menu items; Ko-fi links in README/wiki.

## [1.5.1] - 2026-09-22

### Added
- App icon: teal calendar with a high-contrast bell badge (the app previously shipped with no icon).

## [1.5.0] - 2026-09-17

### Added
- `escalationRepeats` config field (default 3, previously hardcoded) with a stepper in Settings → Alerts. Pair a short `escalationSeconds` with a higher repeat count (e.g. 45 and 8) for a ring that keeps going and that a single ACK ends.

### Changed
- MeetAlert now owns the alert repetition itself instead of relying on the ntfy Android app's "Keep alerting for highest priority" setting, which cannot be silenced from a notification action. Leave that setting off. Escalation still hard-stops 15 minutes after the meeting's start; test mode caps at one resend.
- README explains why ntfy's insistent ring is not used; the incorrect claim that ACK/Snooze stops insistent ringing is removed.

## [1.4.0] - 2026-09-08

### Added
- Redesigned alert popup: live countdown in large monospaced digits (minutes → seconds → `now` → minutes late).
- Urgency drives the whole card: cyan more than a minute out, amber inside the last minute, coral once started; state word, icon, rim width and countdown unit change together.
- Escalation visible on the desktop: once an unacked push has gone to the phone, the card says "Not acknowledged - phone alerted", pulses its rim and replays a sound.
- A color per calendar: name and color dot on every alert, defaulting to the Calendar.app color and overridable in Settings → Calendars (`calendarColors`).
- Ranked actions: `Join <provider>` is the one filled button, then `Snooze 5m`, `Dismiss`, `Ignore`, and a `More` menu with the remaining snoozes; with no meeting link, `Dismiss` takes the filled slot.
- Keyboard shortcuts after clicking the card: ↩/J join, 5 snooze 5m, 1 snooze 1m, T until start, esc snooze; ⌘D dismiss and ⌘⇧I ignore need a modifier on purpose.
- Menu bar icon carries state (calendar, clock, badged clock, filled clock, warning triangle); text reads `in 12m · Title`; dropdown groups meetings under "Next up" with an Ignore submenu.
- Slide-in/out animation; Reduce Motion falls back to fades, Increase Contrast to an opaque background.

### Changed
- Phone push titles and bodies state the meeting's state with a matching emoji tag; escalation pushes are titled "Not acknowledged" and numbered "Alert n of 3"; tapping the body opens the meeting link; the Join action names the provider.
- `MEETALERT_TEST=1` now uses a separate test config directory, so a test run never touches your real ntfy topic or alert state.

## [1.3.1] - 2026-08-26

### Added
- Every upcoming meeting with a video-call link is a clickable Join row in the menu bar. It only opens the link and does not acknowledge the meeting.
- Link detection also recognises GoToMeeting, Jitsi, Chime, BlueJeans and RingCentral (on top of Zoom, Google Meet, Teams, Webex, Whereby).

## [1.3.0] - 2026-08-19

### Added
- Pre-ignore picker: Settings → Ignore lists the next 7 days of meetings; ignore any before it alerts ("This time only" / "Whole series"), and un-ignore from the "Currently ignored" list.
- Tabbed Settings (Alerts / Ignore / Calendars / Phone) with grouped forms and plain-language captions.
- Minute-precision morning agenda time via a native time picker (`agendaTime`; legacy `agendaHour` migrates automatically).

### Fixed
- Ignoring a recurring meeting from the popup/menu now ignores the whole series (previously next week's alert fired again).
- Morning agenda now honors ignores.

## [1.2.0] - 2026-08-19

### Changed
- Dismiss is final: Dismiss/ACK/Join on any of a meeting's alerts marks the whole occurrence done, suppressing remaining offsets and dropping pending snoozes. Snooze still brings the alert back.
- Phone ACK and Snooze 5m buttons now remove the notification from the phone.

### Removed
- The "Meeting ends" 2-minute overrun warning and its `endWarning` config field (an old key in `config.json` is ignored).

## [1.1.1] - 2026-08-12

### Fixed
- Safer screen-lock detection, login-item removal now sticks, panel/timer robustness, calendar-selection edge cases, silent phone-ack echoes.

## [1.1.0] - 2026-08-12

### Added
- Multi-offset alerts (any times before/after start), away-aware repeating escalation, one-tap Join, push actions (ACK/Join/Snooze), overrun guard, morning agenda.
- Full UTF-8 push titles via the ntfy JSON API.

### Fixed
- Calendar-picker and upgrade-safety issues found in a full review.

## [1.0.0] - 2026-08-12

First release.

### Added
- Menu-bar meeting alerts: unmissable popup, ntfy phone push with ACK, urgent escalation, snooze 1m/5m/till-start, calendar picker, keyword filters, late-alert window, login item.

[Unreleased]: https://github.com/roypadina/MeetAlert/compare/v1.5.6...HEAD
[1.5.6]: https://github.com/roypadina/MeetAlert/compare/v1.5.5...v1.5.6
[1.5.5]: https://github.com/roypadina/MeetAlert/compare/v1.5.4...v1.5.5
[1.5.4]: https://github.com/roypadina/MeetAlert/compare/v1.5.3...v1.5.4
[1.5.3]: https://github.com/roypadina/MeetAlert/compare/v1.5.2...v1.5.3
[1.5.2]: https://github.com/roypadina/MeetAlert/compare/v1.5.1...v1.5.2
[1.5.1]: https://github.com/roypadina/MeetAlert/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/roypadina/MeetAlert/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/roypadina/MeetAlert/compare/v1.3.1...v1.4.0
[1.3.1]: https://github.com/roypadina/MeetAlert/compare/v1.3.0...v1.3.1
[1.3.0]: https://github.com/roypadina/MeetAlert/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/roypadina/MeetAlert/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/roypadina/MeetAlert/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/roypadina/MeetAlert/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/roypadina/MeetAlert/releases/tag/v1.0.0
