## 0.3.0

- Migrate Android plugin to Built-in Kotlin. Requires Flutter 3.44 or later.
- Fix file descriptor and SoundPool leaks on Android.

## 0.2.0

- Add Swift Package Manager support for iOS

## 0.1.3

- Release audio session when app is backgrounded to avoid unnecessary battery
  drain.

## 0.1.2

- Fix a potential crash on Android due to a java.util.ConcurrentModificationException

## 0.1.1

- Run android platform side handlers in a background thread.

## 0.1.0

- Allow playing multiple sounds at the same time, with the `maxStreams`
  parameter in `initialize`.
- Run iOS platform side handlers in a background thread.

## 0.0.2

- Make sure the sound is loaded when `load`'s Future is resolved on Android.

## 0.0.1

Initial release:
- Added `load` function to load a sound file from a path
- Added `play` function to play a sound
