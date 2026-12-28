# cordova-plugin-levelplay

Four Cordova plugins in `packages/`, published to npm with one shared version. Read `README.md` first: it has the commands, the SDK versions and the release steps.

- Keep the function names, arguments and events of `packages/levelplay/www/levelplay.js`: existing addons call them. A change there needs the same change on Android, iOS and in `test/plugins.test.js`.
- The native code reads and writes its state on the main thread only.
- In `plugin.xml`, name the Android manifest `AndroidManifest.xml` in both `config-file` and `edit-config`. With two different paths, Cordova keeps two copies and the last one saved drops the changes of the other.
- This repository is public. Put no app keys, ad unit ids, internal names or machine paths in it, in its issues or in its pull requests.
