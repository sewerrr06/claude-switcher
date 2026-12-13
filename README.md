# Claude Switcher

A macOS menu bar app for switching between Claude Desktop profiles. The interface is in Ukrainian. The personal profile uses the default Claude data folder. Other profiles use separate data folders and require their own sign-in.

## Install

Install Claude Desktop and the Xcode Command Line Tools on macOS 13 or newer. Run `sh build.sh`, then open **Claude Switcher** from ~/Applications.

Use the menu bar or Control–Option–1 through 9 to switch profiles. Save unfinished work first. Switching can close running Claude Desktop instances. The app supports adding profiles, editing the profile list and launching at login.

Run `sh test.sh` to test the profile-selection logic. Profile settings live under ~/Library/Application Support/ClaudeSwitcher. Keep session data and configuration private.

Independent project, not affiliated with Anthropic.
