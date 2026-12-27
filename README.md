# cordova-plugin-levelplay

Cordova plugins for [Unity LevelPlay](https://docs.unity.com/en-us/grow/levelplay/sdk) (formerly ironSource) 9: rewarded video, interstitial and banner ads on Android and iOS.

They replace `chadori-mobile-ironsource` 1.0.0 and three of its mediation adapters. The JavaScript functions, their arguments and the window events are the same, so code written for that plugin works without a change.

> **Note:** This is a manual fork of the `chadori-mobile-ironsource` plugins by Chadori, not a GitHub fork, so it has no shared Git history with them. The native code, the JavaScript file, the tests and the demo app were written again for LevelPlay 9. The JavaScript interface, parts of the plugin manifests, some SKAdNetwork ID lists and the Android network security configuration come from the original plugins. Chadori does not maintain or support this version: report problems [here](https://github.com/GenvidTechnologies/cordova-plugin-levelplay/issues).

| Package | Content | Android | iOS pod |
|---|---|---|---|
| `@genvidtech/cordova-plugin-levelplay` | The bridge and the LevelPlay SDK | `mediation-sdk` 9.8.0 | `IronSourceSDK` 9.8.0.0 |
| `@genvidtech/cordova-plugin-levelplay-admob` | AdMob | `admob-adapter` 5.9.0, `play-services-ads` 25.3.0 | `IronSourceAdMobAdapter` 5.20.0.0 |
| `@genvidtech/cordova-plugin-levelplay-meta` | Meta Audience Network | `facebook-adapter` 5.8.0, `audience-network-sdk` 6.22.1 | `IronSourceFacebookAdapter` 5.6.0.0 |
| `@genvidtech/cordova-plugin-levelplay-unityads` | Unity Ads | `unityads-adapter` 5.17.0, `unity-ads` 4.22.0 | `IronSourceUnityAdsAdapter` 5.14.0.0 |

Requires cordova-android 12 or later and cordova-ios 7 or later. The Meta adapter needs an iOS deployment target of 15.0, the AdMob adapter 13.0.

## Install

```bash
cordova plugin add @genvidtech/cordova-plugin-levelplay \
    --variable LEVELPLAY_ANDROID_REWARDED_AD_UNIT_ID=... \
    --variable LEVELPLAY_IOS_REWARDED_AD_UNIT_ID=...
cordova plugin add @genvidtech/cordova-plugin-levelplay-admob \
    --variable ADMOB_ANDROID_APP_ID=ca-app-pub-... \
    --variable ADMOB_IOS_APP_ID=ca-app-pub-...
cordova plugin add @genvidtech/cordova-plugin-levelplay-meta
cordova plugin add @genvidtech/cordova-plugin-levelplay-unityads
```

LevelPlay 9 loads ads by ad unit id. Find the ids in the LevelPlay dashboard, under Setup > Ad Units. Each has a variable:

- `LEVELPLAY_ANDROID_REWARDED_AD_UNIT_ID`, `LEVELPLAY_ANDROID_INTERSTITIAL_AD_UNIT_ID`, `LEVELPLAY_ANDROID_BANNER_AD_UNIT_ID`
- `LEVELPLAY_IOS_REWARDED_AD_UNIT_ID`, `LEVELPLAY_IOS_INTERSTITIAL_AD_UNIT_ID`, `LEVELPLAY_IOS_BANNER_AD_UNIT_ID`

The default, `none`, turns the format off. The app still initializes, and a request for that format fails with an event.

The SDK versions are variables too: see the `<preference>` elements of each `plugin.xml`. The AdMob adapter stays at 5.9.0 on Android because 5.10.0 and later use the Google Ads Next Gen SDK instead of `play-services-ads`.

On iOS, some ad networks load media over HTTP. Cordova sets App Transport Security from the `<access>` elements of `config.xml`, so use `<access origin="*" />` there. A plugin can't set it, because `cordova prepare` replaces the entry.

## Use

```js
window.addEventListener('initializationCompleted', () => { /* ... */ });
window.addEventListener('rewardedVideoAvailabilityChanged', (event) => { /* event.isAvailable */ });
window.addEventListener('rewardedVideoRewardReceived', (event) => { /* event.rewardName, event.rewardAmount */ });

IronSource.initialize(appKey, 1, '', onSuccess, onError);
IronSource.showRewardedVideo(placementName, onSuccess, onError);

IronSource.createInterstitial(onSuccess, onError); // then wait for interstitialReady
IronSource.showInterstitial(placementName, onSuccess, onError);
```

[`packages/levelplay/www/levelplay.js`](packages/levelplay/www/levelplay.js) lists every function, and [`test/plugins.test.js`](test/plugins.test.js) every event.

`initializationCompleted` also comes when the initialization fails, for example without a network, so an app that waits for it never blocks. The bridge then tries again in the background, and `rewardedVideoAvailabilityChanged` tells when an ad is ready.

To check an integration, call `IronSource.validateIntegration` and read the device log.

## Differences from chadori-mobile-ironsource

- Rewarded ads: LevelPlay 9 doesn't load them by itself. The bridge loads one after the initialization and after each ad, and retries a failed load after 5 seconds, then after twice as long each time, up to 5 minutes.
- `rewardedVideoStarted` comes right after `rewardedVideoOpened`, and `rewardedVideoEnded` right before `rewardedVideoClosed`. LevelPlay 9 has no callback for either.
- `rewardedVideoRewardReceived` can come after `rewardedVideoClosed`.
- These functions succeed and do nothing: the Offerwall functions, `setVideoServerParams`, `clearVideoServerParams` and `setShouldTrackNetworkState`. `isBannerPlacementCapped` is always false.
- `segmentReceived` never comes: LevelPlay 9 has no callback for it.
- iOS: `initialize` uses the specified user id. The other plugin read its arguments in the wrong order. With the advertising id type, the SDK generates the user id, as before.
- iOS: `userCreationDate` in `setSegment` is in milliseconds since 1970, as on Android. The other plugin counted seconds since 2001.
- iOS: the plugin does not set App Transport Security. See [Install](#install).
- iOS: a banner always overlaps the web view, so `setBannerOverlap` does nothing.
- `age` and `gender` in `setSegment` become custom values.
- Android: `ACCESS_NETWORK_STATE` and `AD_ID` reach the app manifest. The other plugin declares them, but Cordova dropped them at install.
- Android: release builds no longer trust certificate authorities that the user installed. Debug builds do.

## Develop

```bash
npm ci
npm run lint && npm test
npm run demo:setup     # packs the four plugins and installs them in demo/
npm run demo:android   # needs the Android SDK
npm run demo:ios       # needs macOS and Xcode
```

The tests check that the JavaScript interface, the actions of both platforms and the events agree. The Android and iOS workflows compile the demo app with all four plugins. No test shows an ad, so try a new SDK version on a device.

To update an SDK, change its version in `plugin.xml` and in the table above. Check in the adapter's changelog which LevelPlay version it needs.

To release, set the same version in the four `package.json` and `plugin.xml` files, run `npm install`, and push a `vX.Y.Z` tag on `main`. The Publish workflow publishes the four packages.

## License

[MIT](LICENSE). The license keeps Chadori's copyright notice, because parts of this repository come from the original MIT-licensed plugins (see the note at the top).
