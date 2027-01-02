<p align="center"><img src="media/logo.png" width="128" alt="GuildCircle logo"></p>

# GuildCircle

**One shared chat for several guilds**, for World of Warcraft Forever.

Running a main guild and an alt guild? Partnered with a few friendly guilds? GuildCircle gives all of them a single chat, as easy to use as guild chat. No Community, no member limit, no extra channel to manage.

![Chat window](media/screenshots/1-chat-window.jpg)

## How it works

1. One player clicks **Create a new circle**, picks the guilds, and gets a key.
2. They share the key with players in the other guilds.
3. Anyone who pastes the key with **Join with a key** is in the circle chat.

Only players with GuildCircle installed take part, and your normal guild chat is never read, filtered, or changed.

## Features

- **Simple setup:** a short intro on first launch, then two buttons: create a circle or join one.
- **One key:** copy it with one click and share it however you like.
- **Window or tab:** a movable, resizable chat window or a "GuildCircle" tab in your chat frame. Switch with one button.
- **See who is online:** one searchable member list for every guild in the circle (offline members too, if you like), with level, rank and zone. Open it from the GuildCircle icon on the side of the guild window.
- **Guild colors and tags:** every guild gets a short tag such as [CS] and its own message color.
- **Type from anywhere:** the window's input box, the GuildCircle chat tab, or `/gc <message>`.
- **Safe by design:** only messages from members of the guilds in your key are shown, and your ignore list is respected.
- **Light on performance:** event driven, with a send queue that stays within the game's addon message limits.
- **English and Turkish.**

| | |
|---|---|
| ![Chat tab](media/screenshots/2-chat-tab.jpg) | ![Create a circle](media/screenshots/4-create-circle.jpg) |

## Commands

| Command | What it does |
|---|---|
| `/gc` | Open the GuildCircle window |
| `/gc <message>` | Send a message to the circle chat |
| `/guildcircle chat` | Open the chat |
| `/guildcircle members` | Open the member list of the linked guilds |
| `/guildcircle settings` | Open the settings |
| `/guildcircle status` | Show connection details |

## Install

Get it from CurseForge, or copy the `GuildCircle` folder into `World of Warcraft\_forever_\Interface\AddOns`.

## How it works under the hood

- The circle's key holds a hidden chat channel name and password, plus the list of guilds with their tags and colors. It is checksummed, so a damaged key is rejected.
- Messages travel as addon messages over that channel. Long messages are split and reassembled, and sending is queued to stay under the game's rate limits.
- Each guild's online addon users share their guild's member list, so every client can check that a message really comes from a member of a guild in the key.

## Development

The repository layout:

| Path | Contents |
|---|---|
| `GuildCircle/` | The addon itself (this is what gets packaged) |
| `tests/` | A simulated game client and scenario tests |
| `media/` | Logo and screenshots |
| `.pkgmeta` | CurseForge packager settings |

The tests run the real addon code in Lua 5.1 inside Python, with several simulated clients on a fake chat network and a virtual clock.

```
pip install lupa
cd tests
python run.py            # all tests
python run.py typing     # only tests whose name contains "typing"
```

`tests/tools/ikon.py` draws the addon icon and the CurseForge logo (needs `numpy`).

Code comments are in Turkish.

## Releases

Pushing a version tag (for example `GuildCircle-v0.6.2`) lets the CurseForge packager build and upload a new file. Remember to update `## Version` in `GuildCircle.toc` first.

## License

[MIT](LICENSE)
