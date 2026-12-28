'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const Module = require('node:module');
const path = require('node:path');
const { test } = require('node:test');

const packages = path.join(__dirname, '..', 'packages');
const read = (...parts) => fs.readFileSync(path.join(packages, ...parts), 'utf8');

/** Loads levelplay.js with a cordova/exec that records its calls. */
function loadBridge () {
    const calls = [];
    const file = path.join(packages, 'levelplay', 'www', 'levelplay.js');
    const load = Module._load;
    Module._load = (id, ...rest) => (id === 'cordova/exec'
        ? (success, error, service, action, args) => calls.push({ success, error, service, action, args })
        : load(id, ...rest));
    try {
        delete require.cache[file];
        return { bridge: require(file), calls };
    } finally {
        Module._load = load;
    }
}

// The functions of chadori-mobile-ironsource 1.0.0 and the number of their arguments
// before the two callbacks. An addon written for that plugin calls these.
const INTERFACE = {
    validateIntegration: 0, setMode: 1, initialize: 3, setConsent: 1, setCompliance: 1,
    setChildDirected: 1, setDeviceIdOptOut: 1, setMetaData: 2, setMetaDataBool: 2,
    setSegment: 1, setVideoServerParams: 1, clearVideoServerParams: 0,
    setOfferwallCustomParams: 1, setShouldTrackNetworkState: 1, isRewardVideoAvailable: 0,
    showRewardedVideo: 1, getVideoPlacementInfo: 1, isVideoPlacementCapped: 1,
    setDynamicUserID: 1, createInterstitial: 0, isInterstitialReady: 0,
    isInterstitialPlacementCapped: 1, showInterstitial: 1, createBanner: 7, showBanner: 0,
    hideBanner: 0, destroyBanner: 0, isBannerPlacementCapped: 1, showOfferwall: 1,
    getOfferwallCredits: 0, setClientSideCallbacks: 1, getMode: 0, setBannerOverlap: 1
};

const EVENTS = [
    'initializationCompleted',
    'rewardedVideoOpened', 'rewardedVideoClosed', 'rewardedVideoAvailabilityChanged',
    'rewardedVideoRewardReceived', 'rewardedVideoFailed', 'rewardedVideoClicked',
    'rewardedVideoStarted', 'rewardedVideoEnded',
    'interstitialReady', 'interstitialLoadFailed', 'interstitialOpened', 'interstitialClosed',
    'interstitialShowSucceeded', 'interstitialShowFailed', 'interstitialClicked',
    'bannerLoaded', 'bannerLoadFailed', 'bannerClicked', 'bannerScreenPresented',
    'bannerScreenDismissed', 'bannerLeftApplication'
];

test('the bridge exports exactly the chadori-mobile-ironsource functions', () => {
    assert.deepEqual(Object.keys(loadBridge().bridge).sort(), Object.keys(INTERFACE).sort());
});

for (const [name, argCount] of Object.entries(INTERFACE)) {
    test(`${name} passes ${argCount} argument(s) and both callbacks`, () => {
        const { bridge, calls } = loadBridge();
        const args = Array.from({ length: argCount }, (_, i) => `arg${i}`);
        const success = () => {};
        const error = () => {};
        bridge[name](...args, success, error);
        assert.deepEqual(calls, [{ success, error, service: 'LevelPlayPlugin', action: name, args }]);
    });
}

test('initialize turns a null user id into an empty string', () => {
    const { bridge, calls } = loadBridge();
    bridge.initialize('key', undefined, null);
    assert.deepEqual(calls[0].args, ['key', 0, '']);
});

test('both platforms handle every action', () => {
    const java = read('levelplay', 'src', 'android', 'LevelPlayPlugin.java');
    const objc = read('levelplay', 'src', 'ios', 'LevelPlayPlugin.m');
    for (const action of Object.keys(INTERFACE)) {
        assert.ok(java.includes(`case "${action}":`), `Android does not handle ${action}`);
        assert.ok(objc.includes(`- (void)${action}:(CDVInvokedUrlCommand *)command {`),
            `iOS does not handle ${action}`);
    }
});

test('both platforms fire every event', () => {
    const java = read('levelplay', 'src', 'android', 'LevelPlayPlugin.java');
    const objc = read('levelplay', 'src', 'ios', 'LevelPlayPlugin.m');
    for (const event of EVENTS) {
        assert.ok(java.includes(`fire("${event}"`), `Android does not fire ${event}`);
        assert.ok(objc.includes(`fire:@"${event}"`), `iOS does not fire ${event}`);
    }
});

test('the packages share one version, and each plugin.xml matches its package.json', () => {
    const names = fs.readdirSync(packages);
    assert.deepEqual(names.sort(), ['admob', 'levelplay', 'meta', 'unityads']);
    const { version } = JSON.parse(read('levelplay', 'package.json'));
    for (const name of names) {
        const pkg = JSON.parse(read(name, 'package.json'));
        const [, id, xmlVersion] = read(name, 'plugin.xml').match(/<plugin[^>]*\sid="([^"]+)" version="([^"]+)"/);
        assert.deepEqual([pkg.version, xmlVersion, pkg.cordova.id, pkg.name], [version, version, id, id]);
    }
});

test('every variable that a plugin.xml uses is declared in it', () => {
    for (const name of fs.readdirSync(packages)) {
        const xml = read(name, 'plugin.xml');
        const declared = new Set([...xml.matchAll(/<preference name="([A-Z0-9_]+)"/g)].map((m) => m[1]));
        const used = new Set([...xml.matchAll(/\$([A-Z][A-Z0-9_]+)/g)].map((m) => m[1]));
        assert.ok(used.size > 0);
        assert.deepEqual([...used].sort(), [...declared].sort(), name);
    }
});
