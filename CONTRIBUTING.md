# Contributing to Winlator-Plus

Keep changes focused and reproducible. A proposed feature should identify the exact source file or workflow step, explain how it affects launch or performance, and include a test result on a named device or emulator.

Do not commit APKs, private credentials, Android signing keys, proprietary Windows software, or downloaded commercial game files. Build artifacts belong in Actions artifacts or releases, not in Git history.

For runtime changes, test these cases separately:

- Box64 startup with DynaCache disabled.
- Box64 startup with DynaCache enabled.
- Slow-time disabled and enabled.
- At least one ordinary Wine application before testing a demanding game.

Please keep unverified ideas clearly marked as experimental. A performance claim should include FPS methodology, graphics driver, resolution, container settings, and whether the measurement is CPU- or GPU-limited.
