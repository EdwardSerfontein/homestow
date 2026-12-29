# Homestow

All the Stow apps in one place, for Windows. One of the Stow apps.

- **One box**: type words to search everything (in Findstow), or paste a web address to save the
  article (Sitestow) or download the video (Reelstow).
- **Projects** gather scenes, articles, book pages, podcast moments and files about one thing.
  Choose **Add to a project** in the other apps. A project can have a book in Talestow: its scenes,
  and what is pinned to them, are then in the project too.
- **Back up** your books, saved articles, highlights, projects, transcripts, lists and settings in
  one .zip, checked by reading it back. A text file in it says how to put things back.
- **Open** any of the five with a click, or with **Ctrl+1** to **Ctrl+5**. An app that is already
  open comes forward.
- **See what is going on** in each: downloads, new episodes, articles to read, words written today.
- **Carry on with** what you had open last: a scene in Talestow, a page in Libstow, an article in
  Sitestow, a new episode in Reelstow. Each opens at its place.
- **Ctrl+Alt+S** opens Homestow from anywhere, even when it isn't running (set by the install script).
- **Close after opening an app** saves memory on a small computer.

| App | For |
|---|---|
| [Reelstow](https://github.com/EdwardSerfontein/reelstow) | video, music and podcasts |
| [Sitestow](https://github.com/EdwardSerfontein/sitestow) | websites and articles to read offline |
| [Libstow](https://github.com/EdwardSerfontein/libstow) | Wikipedia and other books, offline |
| [Findstow](https://github.com/EdwardSerfontein/findstow) | one search across everything |
| [Talestow](https://github.com/EdwardSerfontein/talestow) | writing stories |

Homestow never goes online and never changes the other apps' data: it only reads their databases
in `%LOCALAPPDATA%`, with the SQLite that is part of Windows. An app that isn't installed shows a
link to its page on GitHub.

## Links

The Stow apps hand things to each other by starting the other program with a link:

| Link | Does |
|---|---|
| `homestow://add?title=&from=&text=&link=` | asks which project to put something in |
| `findstow://search?q=` | searches |
| `reelstow://add?url=` | looks at a video |
| `sitestow://save?url=` | saves an article |

They aren't registered with Windows, so web pages can't use them.

## Build and install

You need Flutter (3.50 or later) and Visual Studio with the C++ desktop workload.

```powershell
flutter build windows --release
powershell -ExecutionPolicy Bypass -File scripts\install-windows.ps1
```

`REELSTOW_HOME`, `SITESTOW_HOME`, `LIBSTOW_HOME`, `FINDSTOW_HOME` and `TALESTOW_HOME` point it at
other data folders. `scripts/make_icon.py` draws the icon and copies the other apps' icons.

## Licence

GPL-3.0. See [LICENSE](LICENSE).
