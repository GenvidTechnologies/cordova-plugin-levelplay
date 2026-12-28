#import "LevelPlayPlugin.h"

#import <IronSource/IronSource.h>
#import <UIKit/UIKit.h>

/** The plugin variables use this value for "no ad unit id". */
static NSString *const kUnset = @"none";

static const NSInteger kUserIdSpecified = 2;

static const NSTimeInterval kRetryFirst = 5;
static const NSTimeInterval kRetryMax = 300;

/** Error code of the events that the bridge sends itself, without a call to the SDK. */
static const NSInteger kErrorNotReady = -1;

typedef NS_ENUM(NSInteger, GVInitState) {
    GVInitStateIdle,
    GVInitStateRunning,
    GVInitStateFailed,
    GVInitStateDone
};

@interface LevelPlayPlugin ()

- (void)rewardedLoaded;
- (void)rewardedLoadFailed:(NSError *)error;
- (void)rewardedDisplayed;
- (void)rewardedDisplayFailed:(NSError *)error;
- (void)rewardedRewarded:(LPMReward *)reward info:(LPMAdInfo *)info;
- (void)rewardedClicked:(LPMAdInfo *)info;
- (void)rewardedClosed;

- (void)interstitialLoaded;
- (void)interstitialLoadFailed:(NSError *)error;

- (void)bannerLoaded;

- (void)fire:(NSString *)event data:(NSDictionary *)data;
- (void)fire:(NSString *)event error:(NSError *)error;

@end

// The delegate protocols of the three ad formats share their method names, so each
// format has its own delegate object.

#pragma mark - Delegates

@interface GVRewardedDelegate : NSObject <LPMRewardedAdDelegate>
@property (nonatomic, weak) LevelPlayPlugin *plugin;
@end

@implementation GVRewardedDelegate

- (void)didLoadAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin rewardedLoaded];
}

- (void)didFailToLoadAdWithAdUnitId:(NSString *)adUnitId error:(NSError *)error {
    [self.plugin rewardedLoadFailed:error];
}

- (void)didDisplayAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin rewardedDisplayed];
}

- (void)didFailToDisplayAdWithAdInfo:(LPMAdInfo *)adInfo error:(NSError *)error {
    [self.plugin rewardedDisplayFailed:error];
}

- (void)didRewardAdWithAdInfo:(LPMAdInfo *)adInfo reward:(LPMReward *)reward {
    [self.plugin rewardedRewarded:reward info:adInfo];
}

- (void)didClickAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin rewardedClicked:adInfo];
}

- (void)didCloseAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin rewardedClosed];
}

@end

@interface GVInterstitialDelegate : NSObject <LPMInterstitialAdDelegate>
@property (nonatomic, weak) LevelPlayPlugin *plugin;
@end

@implementation GVInterstitialDelegate

- (void)didLoadAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin interstitialLoaded];
}

- (void)didFailToLoadAdWithAdUnitId:(NSString *)adUnitId error:(NSError *)error {
    [self.plugin interstitialLoadFailed:error];
}

- (void)didDisplayAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin fire:@"interstitialOpened" data:nil];
    [self.plugin fire:@"interstitialShowSucceeded" data:nil];
}

- (void)didFailToDisplayAdWithAdInfo:(LPMAdInfo *)adInfo error:(NSError *)error {
    [self.plugin fire:@"interstitialShowFailed" error:error];
}

- (void)didClickAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin fire:@"interstitialClicked" data:nil];
}

- (void)didCloseAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self.plugin fire:@"interstitialClosed" data:nil];
}

@end

/** One object for each banner. A destroyed banner loses its delegate, and so its callbacks. */
@interface GVBannerDelegate : NSObject <LPMBannerAdViewDelegate>
@property (nonatomic, weak) LevelPlayPlugin *plugin;
@end

@implementation GVBannerDelegate

// The SDK does not say on which thread it calls this delegate.
- (void)onMain:(void (^)(LevelPlayPlugin *plugin))action {
    dispatch_async(dispatch_get_main_queue(), ^{
        LevelPlayPlugin *plugin = self.plugin;
        if (plugin) action(plugin);
    });
}

- (void)didLoadAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin bannerLoaded];
    }];
}

- (void)didFailToLoadAdWithAdUnitId:(NSString *)adUnitId error:(NSError *)error {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin fire:@"bannerLoadFailed" error:error];
    }];
}

- (void)didClickAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin fire:@"bannerClicked" data:nil];
    }];
}

- (void)didExpandAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin fire:@"bannerScreenPresented" data:nil];
    }];
}

- (void)didCollapseAdWithAdInfo:(LPMAdInfo *)adInfo {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin fire:@"bannerScreenDismissed" data:nil];
    }];
}

- (void)didLeaveAppWithAdInfo:(LPMAdInfo *)adInfo {
    [self onMain:^(LevelPlayPlugin *plugin) {
        [plugin fire:@"bannerLeftApplication" data:nil];
    }];
}

@end

#pragma mark - Plugin

@implementation LevelPlayPlugin {
    BOOL _rewardedEnabled;
    BOOL _interstitialEnabled;
    BOOL _bannerEnabled;
    BOOL _offerwallEnabled;

    GVInitState _initState;
    BOOL _initAnnounced;
    LPMInitRequest *_initRequest;
    NSInteger _initFailures;

    LPMRewardedAd *_rewardedAd;
    GVRewardedDelegate *_rewardedDelegate;
    BOOL _rewardedAvailable;
    NSInteger _rewardedFailures;

    LPMInterstitialAd *_interstitialAd;
    GVInterstitialDelegate *_interstitialDelegate;
    BOOL _interstitialLoading;
    BOOL _interstitialRequested;

    LPMBannerAdView *_bannerView;
    LPMAdSize *_bannerSize;
    GVBannerDelegate *_bannerDelegate;
    BOOL _bannerLoaded;
    BOOL _bannerTop;
    BOOL _bannerAutoShow;
}

- (void)pluginInitialize {
    [super pluginInitialize];
    _rewardedEnabled = YES;
    _interstitialEnabled = YES;
    _bannerEnabled = YES;
}

- (void)onReset {
    // The page that created the banner is gone.
    [self removeBanner];
}

#pragma mark - General

- (void)validateIntegration:(CDVInvokedUrlCommand *)command {
    [LevelPlay validateIntegration];
    [self succeed:command];
}

- (void)setMode:(CDVInvokedUrlCommand *)command {
    NSDictionary *mode = [command argumentAtIndex:0 withDefault:@{} andClass:[NSDictionary class]];
    if ([mode.allValues containsObject:[NSNull null]]) {
        [self.commandDelegate
            sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                               messageAsString:@"Invalid arguments for \"setMode\"."]
                  callbackId:command.callbackId];
        return;
    }
    _rewardedEnabled = [mode[@"reward"] boolValue];
    _interstitialEnabled = [mode[@"interstitial"] boolValue];
    _offerwallEnabled = [mode[@"offerwall"] boolValue];
    _bannerEnabled = [mode[@"banner"] boolValue];
    [self succeed:command];
}

- (void)getMode:(CDVInvokedUrlCommand *)command {
    [self succeed:command data:@{
        @"isBanner": @(_bannerEnabled),
        @"isInterstitial": @(_interstitialEnabled),
        @"isRewardedVideo": @(_rewardedEnabled),
        @"isOfferwall": @(_offerwallEnabled)
    }];
}

- (void)initialize:(CDVInvokedUrlCommand *)command {
    // Every call gets one initializationCompleted event, also a repeated one:
    // an app can wait for the event each time a player logs in.
    _initAnnounced = NO;

    switch (_initState) {
        case GVInitStateDone:
            [self announceInit];
            break;
        case GVInitStateRunning:
            break;
        case GVInitStateFailed:
            [self startInit];
            break;
        case GVInitStateIdle: {
            LPMInitRequestBuilder *builder =
                [[LPMInitRequestBuilder alloc] initWithAppKey:[self stringAt:0 of:command]];
            // chadori-mobile-ironsource 1.0.0 never used the advertising id on iOS: it read
            // the arguments in the wrong order. The SDK generates the user id here too,
            // unless the app specifies one.
            NSString *userId = [self stringAt:2 of:command];
            if ([self integerAt:1 of:command] == kUserIdSpecified && userId.length > 0) {
                builder = [builder withUserId:userId];
            }
            _initRequest = [builder build];
            [self startInit];
            break;
        }
    }
    [self succeed:command];
}

- (void)startInit {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startInit) object:nil];
    _initState = GVInitStateRunning;
    __weak LevelPlayPlugin *weakSelf = self;
    [LevelPlay initWithRequest:_initRequest
                    completion:^(LPMConfiguration *_Nullable config, NSError *_Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf initFinishedWithError:error];
        });
    }];
}

- (void)initFinishedWithError:(NSError *)error {
    if (_initState == GVInitStateDone) return;

    if (error) {
        NSLog(@"[LevelPlayPlugin] LevelPlay initialization failed: %@", error);
        _initState = GVInitStateFailed;
        [self performSelector:@selector(startInit)
                   withObject:nil
                   afterDelay:[self retryDelay:_initFailures++]];
        // The app can wait for this event before it goes on, so a failure is announced
        // too. No ad is available until a retry succeeds.
        [self announceInit];
        [self loadRequestedInterstitial];
        return;
    }

    _initState = GVInitStateDone;

    NSString *rewardedId = _rewardedEnabled ? [self adUnitId:@"LevelPlayRewardedAdUnitId"] : nil;
    if (rewardedId) {
        _rewardedDelegate = [[GVRewardedDelegate alloc] init];
        _rewardedDelegate.plugin = self;
        _rewardedAd = [[LPMRewardedAd alloc] initWithAdUnitId:rewardedId];
        [_rewardedAd setDelegate:_rewardedDelegate];
        [self loadRewarded];
    }

    NSString *interstitialId =
        _interstitialEnabled ? [self adUnitId:@"LevelPlayInterstitialAdUnitId"] : nil;
    if (interstitialId) {
        _interstitialDelegate = [[GVInterstitialDelegate alloc] init];
        _interstitialDelegate.plugin = self;
        _interstitialAd = [[LPMInterstitialAd alloc] initWithAdUnitId:interstitialId];
        [_interstitialAd setDelegate:_interstitialDelegate];
    }

    [self announceInit];
    [self loadRequestedInterstitial];
}

- (void)announceInit {
    if (_initAnnounced) return;
    _initAnnounced = YES;
    [self fire:@"initializationCompleted" data:nil];
    // A page that reloaded missed the event for an ad that is already loaded.
    if (_rewardedAvailable) {
        [self fire:@"rewardedVideoAvailabilityChanged" data:@{@"isAvailable": @YES}];
    }
}

/** Returns the ad unit id from config.xml, or nil when none is set. */
- (NSString *)adUnitId:(NSString *)preference {
    // Cordova lowercases the preference names.
    id value = self.commandDelegate.settings[preference.lowercaseString];
    NSString *adUnitId = [value isKindOfClass:[NSString class]]
        ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";
    if (adUnitId.length == 0 || [adUnitId caseInsensitiveCompare:kUnset] == NSOrderedSame) {
        NSLog(@"[LevelPlayPlugin] %@ is not set, so this ad format is off.", preference);
        return nil;
    }
    return adUnitId;
}

#pragma mark - Privacy and targeting

- (void)setConsent:(CDVInvokedUrlCommand *)command {
    [LPMPrivacySettings setGDPRConsent:[self boolAt:0 of:command]];
    [self succeed:command];
}

- (void)setCompliance:(CDVInvokedUrlCommand *)command {
    [self setFlag:@"do_not_sell" to:[self boolAt:0 of:command]];
    [self succeed:command];
}

- (void)setChildDirected:(CDVInvokedUrlCommand *)command {
    [self setFlag:@"is_child_directed" to:[self boolAt:0 of:command]];
    [self succeed:command];
}

- (void)setDeviceIdOptOut:(CDVInvokedUrlCommand *)command {
    // This flag exists on Android only.
    [self succeed:command];
}

- (void)setMetaData:(CDVInvokedUrlCommand *)command {
    [LevelPlay setMetaDataWithKey:[self stringAt:0 of:command] value:[self stringAt:1 of:command]];
    [self succeed:command];
}

- (void)setMetaDataBool:(CDVInvokedUrlCommand *)command {
    [self setFlag:[self stringAt:0 of:command] to:[self boolAt:1 of:command]];
    [self succeed:command];
}

- (void)setFlag:(NSString *)key to:(BOOL)value {
    [LevelPlay setMetaDataWithKey:key value:value ? @"YES" : @"NO"];
}

- (void)setSegment:(CDVInvokedUrlCommand *)command {
    NSDictionary *data = [command argumentAtIndex:0 withDefault:@{} andClass:[NSDictionary class]];
    LPMSegment *segment = [[LPMSegment alloc] init];
    for (NSString *key in data) {
        id value = data[key];
        if (value == [NSNull null]) continue;
        if ([key isEqualToString:@"segmentName"]) {
            segment.segmentName = [value description];
        } else if ([key isEqualToString:@"level"]) {
            segment.level = [value intValue];
        } else if ([key isEqualToString:@"userCreationDate"]) {
            // The value is a JavaScript timestamp, in milliseconds.
            segment.userCreationDate =
                [NSDate dateWithTimeIntervalSince1970:[value doubleValue] / 1000];
        } else if ([key isEqualToString:@"iapTotal"]) {
            segment.iapTotal = [value doubleValue];
        } else if ([key isEqualToString:@"isPaying"]) {
            segment.paying = [value boolValue];
        } else {
            // Also "age" and "gender", which LevelPlay 9 no longer has.
            [segment setCustomValue:[value description] forKey:key];
        }
    }
    [LevelPlay setSegment:segment];
    [self succeed:command];
}

#pragma mark - Rewarded video

- (void)isRewardVideoAvailable:(CDVInvokedUrlCommand *)command {
    [self succeed:command data:@{@"isAvailable": @([_rewardedAd isAdReady])}];
}

- (void)showRewardedVideo:(CDVInvokedUrlCommand *)command {
    if (_rewardedAd) {
        [_rewardedAd showAdWithViewController:self.viewController
                                placementName:[self placementOf:command]];
    } else {
        [self fire:@"rewardedVideoFailed" notReady:@"No rewarded ad is available."];
    }
    [self succeed:command];
}

- (void)getVideoPlacementInfo:(CDVInvokedUrlCommand *)command {
    LPMReward *reward = [_rewardedAd getRewardWithPlacementName:[self placementOf:command]];
    [self succeed:command data:[self reward:reward placement:[self stringAt:0 of:command]]];
}

- (void)isVideoPlacementCapped:(CDVInvokedUrlCommand *)command {
    [self succeed:command
             data:[self capped:[LPMRewardedAd isPlacementCapped:[self stringAt:0 of:command]]
                            of:command]];
}

- (void)setDynamicUserID:(CDVInvokedUrlCommand *)command {
    [LevelPlay setDynamicUserId:[self stringAt:0 of:command]];
    [self succeed:command];
}

/** LevelPlay 9 does not load rewarded ads by itself, so the bridge keeps one loaded. */
- (void)loadRewarded {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(loadRewarded)
                                               object:nil];
    [_rewardedAd loadAd];
}

- (void)setRewardedAvailable:(BOOL)available {
    if (_rewardedAvailable == available) return;
    _rewardedAvailable = available;
    [self fire:@"rewardedVideoAvailabilityChanged" data:@{@"isAvailable": @(available)}];
}

- (void)rewardedLoaded {
    _rewardedFailures = 0;
    [self setRewardedAvailable:YES];
}

- (void)rewardedLoadFailed:(NSError *)error {
    NSLog(@"[LevelPlayPlugin] Rewarded ad not loaded: %@", error);
    [self setRewardedAvailable:[_rewardedAd isAdReady]];
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(loadRewarded)
                                               object:nil];
    if (!_rewardedAvailable) {
        [self performSelector:@selector(loadRewarded)
                   withObject:nil
                   afterDelay:[self retryDelay:_rewardedFailures++]];
    }
}

- (void)rewardedDisplayed {
    [self setRewardedAvailable:NO];
    [self fire:@"rewardedVideoOpened" data:nil];
    // LevelPlay 9 has no "started" callback. The ad starts when it is displayed.
    [self fire:@"rewardedVideoStarted" data:nil];
}

- (void)rewardedDisplayFailed:(NSError *)error {
    [self fire:@"rewardedVideoFailed" error:error];
    [self setRewardedAvailable:[_rewardedAd isAdReady]];
    if (!_rewardedAvailable) [self loadRewarded];
}

- (void)rewardedRewarded:(LPMReward *)reward info:(LPMAdInfo *)info {
    [self fire:@"rewardedVideoRewardReceived" data:[self reward:reward placement:info.placementName]];
}

- (void)rewardedClicked:(LPMAdInfo *)info {
    LPMReward *reward = [_rewardedAd getRewardWithPlacementName:info.placementName];
    [self fire:@"rewardedVideoClicked" data:[self reward:reward placement:info.placementName]];
}

- (void)rewardedClosed {
    // LevelPlay 9 has no "ended" callback, so it is sent just before "closed".
    [self fire:@"rewardedVideoEnded" data:nil];
    [self fire:@"rewardedVideoClosed" data:nil];
    [self loadRewarded];
}

#pragma mark - Interstitial

- (void)createInterstitial:(CDVInvokedUrlCommand *)command {
    [self loadInterstitial];
    [self succeed:command];
}

- (void)loadInterstitial {
    if (_initState == GVInitStateRunning) {
        _interstitialRequested = YES;
    } else if (!_interstitialAd) {
        [self fire:@"interstitialLoadFailed"
          notReady:@"Interstitials are off, or LevelPlay is not initialized."];
    } else if ([_interstitialAd isAdReady]) {
        [self fire:@"interstitialReady" data:nil];
    } else if (!_interstitialLoading) {
        _interstitialLoading = YES;
        [_interstitialAd loadAd];
    }
}

/** Answers a request that came during the initialization. */
- (void)loadRequestedInterstitial {
    if (!_interstitialRequested) return;
    _interstitialRequested = NO;
    [self loadInterstitial];
}

- (void)isInterstitialReady:(CDVInvokedUrlCommand *)command {
    [self succeed:command data:@{@"isReady": @([_interstitialAd isAdReady])}];
}

- (void)isInterstitialPlacementCapped:(CDVInvokedUrlCommand *)command {
    [self succeed:command
             data:[self capped:[LPMInterstitialAd isPlacementCapped:[self stringAt:0 of:command]]
                            of:command]];
}

- (void)showInterstitial:(CDVInvokedUrlCommand *)command {
    if (_interstitialAd) {
        [_interstitialAd showAdWithViewController:self.viewController
                                    placementName:[self placementOf:command]];
    } else {
        [self fire:@"interstitialShowFailed" notReady:@"No interstitial is available."];
    }
    [self succeed:command];
}

- (void)interstitialLoaded {
    _interstitialLoading = NO;
    [self fire:@"interstitialReady" data:nil];
}

- (void)interstitialLoadFailed:(NSError *)error {
    _interstitialLoading = NO;
    [self fire:@"interstitialLoadFailed" error:error];
}

#pragma mark - Banner

- (void)createBanner:(CDVInvokedUrlCommand *)command {
    [self removeBanner];

    NSString *placement = [self placementOf:command];
    _bannerTop = [self boolAt:1 of:command];
    _bannerAutoShow = [self boolAt:5 of:command];

    NSString *adUnitId = _bannerEnabled && _initState == GVInitStateDone
        ? [self adUnitId:@"LevelPlayBannerAdUnitId"] : nil;
    if (!adUnitId) {
        [self fire:@"bannerLoadFailed"
          notReady:@"Banners are off, or LevelPlay is not initialized."];
        [self succeed:command];
        return;
    }

    _bannerSize = [self bannerSize:[self integerAt:2 of:command]
                             width:[self integerAt:3 of:command]
                            height:[self integerAt:4 of:command]
                          adaptive:[self boolAt:6 of:command]];
    LPMBannerAdViewConfigBuilder *builder = [[LPMBannerAdViewConfigBuilder alloc] init];
    [builder setWithAdSize:_bannerSize];
    if (placement) [builder setWithPlacementName:placement];

    _bannerDelegate = [[GVBannerDelegate alloc] init];
    _bannerDelegate.plugin = self;
    _bannerView = [[LPMBannerAdView alloc] initWithAdUnitId:adUnitId config:[builder build]];
    [_bannerView setDelegate:_bannerDelegate];
    [_bannerView loadAdWithViewController:self.viewController];
    [self succeed:command];
}

- (LPMAdSize *)bannerSize:(NSInteger)size
                    width:(NSInteger)width
                   height:(NSInteger)height
                 adaptive:(BOOL)adaptive {
    if (adaptive || size == 3) {
        LPMAdSize *adaptiveSize = [LPMAdSize createAdaptiveAdSize];
        if (adaptiveSize) return adaptiveSize;
    }
    switch (size) {
        case 1:
            return [LPMAdSize largeSize];
        case 2:
            return [LPMAdSize mediumRectangleSize];
        case 4:
            return [LPMAdSize customSizeWithWidth:width height:height];
        default:
            return [LPMAdSize bannerSize];
    }
}

- (void)showBanner:(CDVInvokedUrlCommand *)command {
    [self attachBanner];
    [self succeed:command];
}

- (void)hideBanner:(CDVInvokedUrlCommand *)command {
    [_bannerView removeFromSuperview];
    [self succeed:command];
}

- (void)destroyBanner:(CDVInvokedUrlCommand *)command {
    [self removeBanner];
    [self succeed:command];
}

- (void)isBannerPlacementCapped:(CDVInvokedUrlCommand *)command {
    // LevelPlay 9 does not report this for banners.
    [self succeed:command data:[self capped:NO of:command]];
}

- (void)setBannerOverlap:(CDVInvokedUrlCommand *)command {
    // On iOS a banner always overlaps the web view.
    [self succeed:command];
}

- (void)bannerLoaded {
    _bannerLoaded = YES;
    if (_bannerAutoShow) [self attachBanner];
    [self fire:@"bannerLoaded" data:nil];
}

- (void)attachBanner {
    if (!_bannerView || !_bannerLoaded || _bannerView.superview) return;

    UIView *parent = self.viewController.view;
    UILayoutGuide *safeArea = parent.safeAreaLayoutGuide;
    _bannerView.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:_bannerView];
    [NSLayoutConstraint activateConstraints:@[
        [_bannerView.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_bannerView.widthAnchor constraintEqualToConstant:_bannerSize.width],
        [_bannerView.heightAnchor constraintEqualToConstant:_bannerSize.height],
        _bannerTop
            ? [_bannerView.topAnchor constraintEqualToAnchor:safeArea.topAnchor]
            : [_bannerView.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor]
    ]];
}

- (void)removeBanner {
    [_bannerView removeFromSuperview];
    [_bannerView destroy];
    _bannerDelegate.plugin = nil;
    _bannerDelegate = nil;
    _bannerView = nil;
    _bannerLoaded = NO;
}

#pragma mark - Without an equivalent in LevelPlay 9

- (void)setVideoServerParams:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)clearVideoServerParams:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)setShouldTrackNetworkState:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)setOfferwallCustomParams:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)setClientSideCallbacks:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)showOfferwall:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

- (void)getOfferwallCredits:(CDVInvokedUrlCommand *)command {
    [self succeed:command];
}

#pragma mark - Helpers

- (NSTimeInterval)retryDelay:(NSInteger)failures {
    return MIN(kRetryMax, kRetryFirst * (1 << MIN(failures, 10)));
}

- (NSString *)stringAt:(NSUInteger)index of:(CDVInvokedUrlCommand *)command {
    return [command argumentAtIndex:index withDefault:@"" andClass:[NSString class]];
}

- (NSInteger)integerAt:(NSUInteger)index of:(CDVInvokedUrlCommand *)command {
    return [[command argumentAtIndex:index withDefault:@0 andClass:[NSNumber class]] integerValue];
}

- (BOOL)boolAt:(NSUInteger)index of:(CDVInvokedUrlCommand *)command {
    return [[command argumentAtIndex:index withDefault:@NO andClass:[NSNumber class]] boolValue];
}

/** Returns the first argument, or nil when it is empty: the SDK then uses its default. */
- (NSString *)placementOf:(CDVInvokedUrlCommand *)command {
    NSString *placement = [self stringAt:0 of:command];
    return placement.length > 0 ? placement : nil;
}

- (NSDictionary *)capped:(BOOL)isCapped of:(CDVInvokedUrlCommand *)command {
    return @{@"isCapped": @(isCapped), @"placementName": [self stringAt:0 of:command]};
}

- (NSDictionary *)reward:(LPMReward *)reward placement:(NSString *)placement {
    return @{
        @"placementName": placement ?: @"",
        @"rewardName": reward.name ?: @"",
        @"rewardAmount": @(reward.amount)
    };
}

- (void)succeed:(CDVInvokedUrlCommand *)command {
    [self.commandDelegate sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK]
                                callbackId:command.callbackId];
}

- (void)succeed:(CDVInvokedUrlCommand *)command data:(NSDictionary *)data {
    [self.commandDelegate
        sendPluginResult:[CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                       messageAsDictionary:data]
              callbackId:command.callbackId];
}

- (void)fire:(NSString *)event error:(NSError *)error {
    [self fire:event code:error.code message:error.localizedDescription];
}

- (void)fire:(NSString *)event notReady:(NSString *)message {
    [self fire:event code:kErrorNotReady message:message];
}

- (void)fire:(NSString *)event code:(NSInteger)code message:(NSString *)message {
    [self fire:event data:@{@"error": @{@"code": @(code), @"message": message ?: @""}}];
}

/** Fires a window event. The fields of `data` become properties of the event. */
- (void)fire:(NSString *)event data:(NSDictionary *)data {
    NSString *json = @"{}";
    if (data) {
        NSData *encoded = [NSJSONSerialization dataWithJSONObject:data options:0 error:nil];
        json = [[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding];
    }
    [self.commandDelegate
        evalJs:[NSString stringWithFormat:@"cordova.fireWindowEvent('%@', %@);", event, json]];
}

@end
