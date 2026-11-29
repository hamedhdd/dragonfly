# Developer & Testing Tools

Dev builds (`scripts/build.sh`, bundle id `ir.silversky.dragonfly.dev`) accept debug commands out of the box, writing logs to `/tmp/dragonfly-dev-debug.log`.
Release builds require enabling debug mode first: `defaults write ir.silversky.dragonfly debug -bool true`, then restart the app; logs go to `/tmp/dragonfly-debug.log`.

Build: `swiftc -O lsctl.swift -o lsctl` (same for the other small Swift tools).

- `lsctl <command>`: Control the app remotely over distributed notification `ir.silversky.dragonfly.debug`.
  - Reply: each command carries an `id`, and the app replies on `ir.silversky.dragonfly.debug.reply` with JSON (`id`, `ok`, `error.code`, `data`, `log`). Exit codes: `0` ok, `1` failed, `2` no reply, `3` unknown command, `64` bad usage. Supports `--json`, `--timeout <s>`, and `--no-reply`.
  - State: `state[:<section>,...]` outputs JSON (`build`, `permissions`, `listen`, `room`, `display`, `notes`, `speak`, `ai`, `import`, `update`, `records`, `problem`) with no secrets included. `ping` returns only `build`.
  - Wait: `lsctl --wait '<path> <==|!=|>|<|>=|<=> <value>'` polls `state` until the condition holds (default 10 s timeout).
  - Listening: `start` / `stop` (`start:user` opens the live notes window immediately), `mic:<on|off>`, `hybridState`, `roomEcho:<bypass|on|off>`, `roomGate:off`, `roomEchoSim:<on|off|real>`, `roomMicSilent:<on|off>`, `voiceMicRun:<on|off>`, `micDeniedSim:<on|off>`.
  - Windows & panels: `open`, `panel`, `settings[:speak]`, `micTest`, `micNext`, `micUsers`, `micGuide:<bundle id or name>`, `dock:<on|off>`, `dockRender:<png>`.
  - Hang watchdog: auto-samples main thread stalls > 2 s to `/tmp/dragonfly-dev-debug-hang-<time>.txt`; test with `stall:<s>`.
  - Shortcuts & overlay: `talkKey:...`, `toggleKey:...`, `shortcuts`, `frame`, `place:x,y,w,size`.
  - System mic & interpreting: `sysMic`, `sysMicSet:...`, `sysMicRestore`, `sysMicSwitch`, `sysMicAuto:<on|off>`, `speakMic:...`, `speakOn` / `speakOff`, `speakAsk[:off]`, `speakConfirmed:<on|off>`, `speakFile:<audio>`, `speakOut:<path>`, `speakOutput:<query>`, `speakVP:<on|off>`, `talkDown` / `talkUp`, `handsFree:<on|off>`, `handsFreeDump:<path>`, `speakTest:sample`, `speakTest:voice`, `speakTestBegin` / `speakTestEnd`, `speakTestState`, `speakTestRender:<png>`, `speakTestClose`.
  - Recognizer: `recognizer:<legacy|cloud|auto>` (or `DRAGONFLY_RECOGNIZER=legacy`), `recordTrack:off` (or `DRAGONFLY_RECORD_TRACK=off`), `recordState`.
  - Multi-instance: set `DRAGONFLY_DEBUG_CHANNEL=x` on both app and `lsctl` (`ir.silversky.dragonfly.debug.x`).
  - Export & import: `export:<dir>`, `copy[:<id>]`, `copyNotes[:<id>]`, `fishboneRender:<id>=<png>`, `import:<path>[,...]`, `importState`, `importCancel`, `importRetry:<id>[=<locale>]`, `importNotify`, `exportFolder:<path|off>`, `exportAll`, `rename:<id>=<title>`, `exportState`.
  - Onboarding & AI: `onboarding:<step>[,skip|ask|setup]`, `samplePlay`, `speakers:<on|off>`, `speakerGuess:<id>`, `speakersRender:<id>=<png>`, `aiKeyFile:<path>`, `aiCheck`, `aiRemove`, `aiHide:<on|off>`, `aiState`, `aiSimulate:<429|hijack|timeout|off>`, `translateFail:<n>`, `googleDown:<on|off>`, `aiProvider:<gemini|parspack|offline|openrouter|zenmux|custom>`, `voice:<lang>[=<id>]`, `voicePreview:<lang>=<id>`, `voicePicker:<on|off>`.
  - Display, notes & meeting end: `display:<notes|bar|none>`, `subtitles:<both|translation|original>`, `notesLang:<mine|source>`, `notesNow`, `notesState`, `notesShow:<id>`, `notesReplay:<id>`, `notesCapturable[:off]`, `notesShare:<on|off>`, `endSim:<app,...|off>`, `endTimes:<s,c,g>`, `endKeep`, `endState`, `updateFeed:<url>`, `updateCheck`, `updateInstall`, `updateState`, `loginItem[:on|off]`.
  - Full command list: see `AppModel.debugCommand` in `Sources/Dragonfly/AppModel.swift`.

- `macos-vm/vm.sh setup|start|deploy|listen|ssh|stop`: macOS 14 VM helper (`tart`) for testing legacy speech recognition (`Dragonfly.app`).

## Testing Tips

- Virtual mic regression: run `DRAGONFLY_TEST_MIC=1 swift test --filter SpeakMicTests`.
- Forced locale testing: `defaults write ir.silversky.dragonfly.dev AppleLanguages -array en` (or `fa`, `fr`).
- Helper tools: `mouse`, `key`, `toggle-key`, `winall`, `transcribe`.
