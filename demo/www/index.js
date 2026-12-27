/* global IronSource */
'use strict';

const EVENTS = [
    'initializationCompleted',
    'rewardedVideoAvailabilityChanged', 'rewardedVideoOpened', 'rewardedVideoStarted',
    'rewardedVideoRewardReceived', 'rewardedVideoClicked', 'rewardedVideoEnded',
    'rewardedVideoClosed', 'rewardedVideoFailed',
    'interstitialReady', 'interstitialLoadFailed', 'interstitialOpened',
    'interstitialShowSucceeded', 'interstitialShowFailed', 'interstitialClicked',
    'interstitialClosed'
];

const byId = (id) => document.getElementById(id);
const log = (text) => { byId('log').textContent += text + '\n'; };
const failed = (error) => log('error: ' + JSON.stringify(error));

document.addEventListener('deviceready', () => {
    for (const name of EVENTS) {
        window.addEventListener(name, (event) => log(name + ' ' + JSON.stringify(event)));
    }
    byId('init').onclick = () => IronSource.initialize(byId('appKey').value, 1, '', () => {}, failed);
    byId('rewarded').onclick = () => IronSource.showRewardedVideo('', () => {}, failed);
    byId('load').onclick = () => IronSource.createInterstitial(() => {}, failed);
    byId('interstitial').onclick = () => IronSource.showInterstitial('', () => {}, failed);
});
