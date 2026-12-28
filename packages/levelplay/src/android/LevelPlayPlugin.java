package com.genvidtech.cordova.levelplay;

import android.content.Context;
import android.graphics.Rect;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import com.google.android.gms.ads.identifier.AdvertisingIdClient;
import com.unity3d.mediation.LevelPlay;
import com.unity3d.mediation.LevelPlayAdError;
import com.unity3d.mediation.LevelPlayAdInfo;
import com.unity3d.mediation.LevelPlayAdSize;
import com.unity3d.mediation.LevelPlayConfiguration;
import com.unity3d.mediation.LevelPlayInitError;
import com.unity3d.mediation.LevelPlayInitListener;
import com.unity3d.mediation.LevelPlayInitRequest;
import com.unity3d.mediation.LevelPlayPrivacySettings;
import com.unity3d.mediation.banner.LevelPlayBannerAdView;
import com.unity3d.mediation.banner.LevelPlayBannerAdViewListener;
import com.unity3d.mediation.interstitial.LevelPlayInterstitialAd;
import com.unity3d.mediation.interstitial.LevelPlayInterstitialAdListener;
import com.unity3d.mediation.rewarded.LevelPlayReward;
import com.unity3d.mediation.rewarded.LevelPlayRewardedAd;
import com.unity3d.mediation.rewarded.LevelPlayRewardedAdListener;
import com.unity3d.mediation.segment.LevelPlaySegment;

import org.apache.cordova.CallbackContext;
import org.apache.cordova.CordovaPlugin;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.Iterator;

/**
 * LevelPlay 9 behind the JavaScript interface of chadori-mobile-ironsource 1.0.0.
 *
 * All state is read and written on the main thread.
 */
public class LevelPlayPlugin extends CordovaPlugin {

    private static final String TAG = "LevelPlayPlugin";

    /** The plugin variables use this value for "no ad unit id". */
    private static final String UNSET = "none";

    private static final int USER_ID_ADVERTISING = 0;
    private static final int USER_ID_SPECIFIED = 2;

    private static final long RETRY_FIRST_MS = 5_000;
    private static final long RETRY_MAX_MS = 300_000;

    /** Error code of the events that the bridge sends itself, without a call to the SDK. */
    private static final int ERROR_NOT_READY = -1;

    private enum InitState { IDLE, RUNNING, FAILED, DONE }

    private final Handler main = new Handler(Looper.getMainLooper());

    private boolean rewardedEnabled = true;
    private boolean interstitialEnabled = true;
    private boolean bannerEnabled = true;
    private boolean offerwallEnabled = false;

    private InitState initState = InitState.IDLE;
    private boolean initAnnounced;
    private LevelPlayInitRequest initRequest;
    private int initFailures;

    private LevelPlayRewardedAd rewardedAd;
    private boolean rewardedAvailable;
    private int rewardedFailures;

    private LevelPlayInterstitialAd interstitialAd;
    private boolean interstitialLoading;
    private boolean interstitialRequested;

    private LevelPlayBannerAdView bannerView;
    private boolean bannerLoaded;
    private boolean bannerShowing;
    private boolean bannerTop;
    private boolean bannerAutoShow;
    private boolean bannerOverlap = true;

    private final Runnable initRetry = this::startInit;
    private final Runnable rewardedRetry = this::loadRewarded;

    @Override
    public boolean execute(String action, JSONArray args, CallbackContext callback) {
        main.post(() -> {
            try {
                run(action, args, callback);
            } catch (JSONException e) {
                callback.error("Invalid arguments for \"" + action + "\": " + e.getMessage());
            }
        });
        return true;
    }

    @Override
    public void onReset() {
        // The page that created the banner is gone.
        main.post(this::destroyBanner);
    }

    @Override
    public void onDestroy() {
        main.removeCallbacksAndMessages(null);
        destroyBanner();
        super.onDestroy();
    }

    private void run(String action, JSONArray args, CallbackContext callback) throws JSONException {
        switch (action) {
            case "validateIntegration":
                LevelPlay.validateIntegration(context());
                break;
            case "setMode": {
                JSONObject mode = args.getJSONObject(0);
                rewardedEnabled = mode.getBoolean("reward");
                interstitialEnabled = mode.getBoolean("interstitial");
                offerwallEnabled = mode.getBoolean("offerwall");
                bannerEnabled = mode.getBoolean("banner");
                break;
            }
            case "getMode":
                callback.success(new JSONObject()
                    .put("isBanner", bannerEnabled)
                    .put("isInterstitial", interstitialEnabled)
                    .put("isRewardedVideo", rewardedEnabled)
                    .put("isOfferwall", offerwallEnabled));
                return;
            case "initialize":
                initialize(args.getString(0), args.getInt(1), args.getString(2));
                break;

            case "setConsent":
                LevelPlayPrivacySettings.setGDPRConsent(args.getBoolean(0));
                break;
            case "setCompliance":
                LevelPlay.setMetaData("do_not_sell", String.valueOf(args.getBoolean(0)));
                break;
            case "setChildDirected":
                LevelPlay.setMetaData("is_child_directed", String.valueOf(args.getBoolean(0)));
                break;
            case "setDeviceIdOptOut":
                LevelPlay.setMetaData("is_deviceid_optout", String.valueOf(args.getBoolean(0)));
                break;
            case "setMetaData":
                LevelPlay.setMetaData(args.getString(0), args.getString(1));
                break;
            case "setMetaDataBool":
                LevelPlay.setMetaData(args.getString(0), String.valueOf(args.getBoolean(1)));
                break;
            case "setSegment":
                LevelPlay.setSegment(segment(args.getJSONObject(0)));
                break;

            case "isRewardVideoAvailable":
                callback.success(new JSONObject()
                    .put("isAvailable", rewardedAd != null && rewardedAd.isAdReady()));
                return;
            case "showRewardedVideo":
                showRewarded(optString(args, 0));
                break;
            case "getVideoPlacementInfo":
                callback.success(reward(
                    rewardedAd == null ? null : rewardedAd.getReward(optString(args, 0)),
                    optString(args, 0)));
                return;
            case "isVideoPlacementCapped":
                callback.success(capped(args,
                    LevelPlayRewardedAd.isPlacementCapped(optString(args, 0))));
                return;
            case "setDynamicUserID":
                LevelPlay.setDynamicUserId(args.getString(0));
                break;

            case "createInterstitial":
                loadInterstitial();
                break;
            case "isInterstitialReady":
                callback.success(new JSONObject()
                    .put("isReady", interstitialAd != null && interstitialAd.isAdReady()));
                return;
            case "isInterstitialPlacementCapped":
                callback.success(capped(args,
                    LevelPlayInterstitialAd.isPlacementCapped(optString(args, 0))));
                return;
            case "showInterstitial":
                showInterstitial(optString(args, 0));
                break;

            case "createBanner":
                createBanner(args);
                break;
            case "showBanner":
                showBanner();
                break;
            case "hideBanner":
                hideBanner();
                break;
            case "destroyBanner":
                destroyBanner();
                break;
            case "isBannerPlacementCapped":
                callback.success(capped(args, false));
                return;
            case "setBannerOverlap":
                bannerOverlap = args.getBoolean(0);
                break;

            // LevelPlay 9 has no equivalent for these.
            case "setVideoServerParams":
            case "clearVideoServerParams":
            case "setShouldTrackNetworkState":
            case "setOfferwallCustomParams":
            case "setClientSideCallbacks":
            case "showOfferwall":
            case "getOfferwallCredits":
                Log.d(TAG, action + " has no effect with LevelPlay 9.");
                break;

            default:
                callback.error("\"" + action + "\" is not a LevelPlayPlugin action.");
                return;
        }
        callback.success();
    }

    // Initialization

    private void initialize(String appKey, int userIdType, String userId) {
        // Every call gets one initializationCompleted event, also a repeated one:
        // an app can wait for the event each time a player logs in.
        initAnnounced = false;

        if (initState == InitState.DONE) {
            announceInit();
            return;
        }
        if (initState == InitState.RUNNING) return;
        if (initState == InitState.FAILED) {
            startInit();
            return;
        }

        initState = InitState.RUNNING;
        if (userIdType != USER_ID_ADVERTISING) {
            prepareInit(appKey, userIdType == USER_ID_SPECIFIED ? userId : "");
            return;
        }
        // The advertising id must be read off the main thread.
        cordova.getThreadPool().execute(() -> {
            String advertisingId = readAdvertisingId();
            main.post(() -> prepareInit(appKey, advertisingId));
        });
    }

    private void prepareInit(String appKey, String userId) {
        LevelPlayInitRequest.Builder builder = new LevelPlayInitRequest.Builder(appKey);
        if (!userId.isEmpty()) builder.withUserId(userId);
        initRequest = builder.build();
        startInit();
    }

    private void startInit() {
        main.removeCallbacks(initRetry);
        initState = InitState.RUNNING;
        LevelPlay.init(context(), initRequest, new LevelPlayInitListener() {
            @Override
            public void onInitSuccess(LevelPlayConfiguration configuration) {
                main.post(LevelPlayPlugin.this::onInitSucceeded);
            }

            @Override
            public void onInitFailed(LevelPlayInitError error) {
                main.post(() -> onInitFailure(error));
            }
        });
    }

    private void onInitSucceeded() {
        if (initState == InitState.DONE) return;
        initState = InitState.DONE;

        if (rewardedEnabled) {
            String id = adUnitId("LevelPlayRewardedAdUnitId");
            if (id != null) {
                rewardedAd = new LevelPlayRewardedAd(id);
                rewardedAd.setListener(new RewardedListener());
                loadRewarded();
            }
        }
        if (interstitialEnabled) {
            String id = adUnitId("LevelPlayInterstitialAdUnitId");
            if (id != null) {
                interstitialAd = new LevelPlayInterstitialAd(id);
                interstitialAd.setListener(new InterstitialListener());
            }
        }
        announceInit();
        loadRequestedInterstitial();
    }

    private void onInitFailure(LevelPlayInitError error) {
        if (initState == InitState.DONE) return;
        Log.w(TAG, "LevelPlay initialization failed: " + error);
        initState = InitState.FAILED;
        main.postDelayed(initRetry, retryDelay(initFailures++));
        // The app can wait for this event before it goes on, so a failure is announced
        // too. No ad is available until a retry succeeds.
        announceInit();
        loadRequestedInterstitial();
    }

    private void announceInit() {
        if (initAnnounced) return;
        initAnnounced = true;
        fire("initializationCompleted", null);
        // A page that reloaded missed the event for an ad that is already loaded.
        if (rewardedAvailable) {
            fire("rewardedVideoAvailabilityChanged", json("isAvailable", true));
        }
    }

    private String readAdvertisingId() {
        try {
            AdvertisingIdClient.Info info = AdvertisingIdClient.getAdvertisingIdInfo(context());
            String id = info.getId();
            return info.isLimitAdTrackingEnabled() || id == null ? "" : id;
        } catch (Exception e) {
            Log.i(TAG, "No advertising id: LevelPlay generates the user id.", e);
            return "";
        }
    }

    /** Returns the ad unit id from config.xml, or null when none is set. */
    private String adUnitId(String preference) {
        String id = preferences.getString(preference, "").trim();
        if (id.isEmpty() || id.equalsIgnoreCase(UNSET)) {
            Log.w(TAG, preference + " is not set, so this ad format is off.");
            return null;
        }
        return id;
    }

    private static LevelPlaySegment segment(JSONObject data) throws JSONException {
        LevelPlaySegment segment = new LevelPlaySegment();
        for (Iterator<String> keys = data.keys(); keys.hasNext(); ) {
            String key = keys.next();
            if (data.isNull(key)) continue;
            switch (key) {
                case "segmentName":
                    segment.setSegmentName(data.getString(key));
                    break;
                case "level":
                    segment.setLevel(data.getInt(key));
                    break;
                case "userCreationDate":
                    segment.setUserCreationDate(data.getLong(key));
                    break;
                case "iapTotal":
                    segment.setIapTotal(data.getDouble(key));
                    break;
                case "isPaying":
                    segment.setPaying(data.getBoolean(key));
                    break;
                default:
                    // Also "age" and "gender", which LevelPlay 9 no longer has.
                    segment.setCustom(key, data.getString(key));
            }
        }
        return segment;
    }

    // Rewarded video

    /** LevelPlay 9 does not load rewarded ads by itself, so the bridge keeps one loaded. */
    private void loadRewarded() {
        main.removeCallbacks(rewardedRetry);
        if (rewardedAd != null) rewardedAd.loadAd();
    }

    private void showRewarded(String placement) {
        if (rewardedAd == null) {
            fire("rewardedVideoFailed", error(ERROR_NOT_READY, "No rewarded ad is available."));
        } else if (placement.isEmpty()) {
            rewardedAd.showAd(cordova.getActivity());
        } else {
            rewardedAd.showAd(cordova.getActivity(), placement);
        }
    }

    private void setRewardedAvailable(boolean available) {
        if (rewardedAvailable == available) return;
        rewardedAvailable = available;
        fire("rewardedVideoAvailabilityChanged", json("isAvailable", available));
    }

    private class RewardedListener implements LevelPlayRewardedAdListener {
        @Override
        public void onAdLoaded(LevelPlayAdInfo info) {
            main.post(() -> {
                rewardedFailures = 0;
                setRewardedAvailable(true);
            });
        }

        @Override
        public void onAdLoadFailed(LevelPlayAdError error) {
            main.post(() -> {
                Log.i(TAG, "Rewarded ad not loaded: " + error);
                setRewardedAvailable(rewardedAd.isAdReady());
                main.removeCallbacks(rewardedRetry);
                if (!rewardedAvailable) {
                    main.postDelayed(rewardedRetry, retryDelay(rewardedFailures++));
                }
            });
        }

        @Override
        public void onAdDisplayed(LevelPlayAdInfo info) {
            main.post(() -> {
                setRewardedAvailable(false);
                fire("rewardedVideoOpened", null);
                // LevelPlay 9 has no "started" callback. The ad starts when it is displayed.
                fire("rewardedVideoStarted", null);
            });
        }

        @Override
        public void onAdDisplayFailed(LevelPlayAdError error, LevelPlayAdInfo info) {
            main.post(() -> {
                fire("rewardedVideoFailed", error(error.getErrorCode(), error.getErrorMessage()));
                setRewardedAvailable(rewardedAd.isAdReady());
                if (!rewardedAvailable) loadRewarded();
            });
        }

        @Override
        public void onAdRewarded(LevelPlayReward reward, LevelPlayAdInfo info) {
            main.post(() -> fire("rewardedVideoRewardReceived", reward(reward, placement(info))));
        }

        @Override
        public void onAdClicked(LevelPlayAdInfo info) {
            main.post(() -> fire("rewardedVideoClicked",
                reward(rewardedAd.getReward(placement(info)), placement(info))));
        }

        @Override
        public void onAdClosed(LevelPlayAdInfo info) {
            main.post(() -> {
                // LevelPlay 9 has no "ended" callback, so it is sent just before "closed".
                fire("rewardedVideoEnded", null);
                fire("rewardedVideoClosed", null);
                loadRewarded();
            });
        }
    }

    // Interstitial

    private void loadInterstitial() {
        if (initState == InitState.RUNNING) {
            interstitialRequested = true;
        } else if (interstitialAd == null) {
            fire("interstitialLoadFailed", error(ERROR_NOT_READY,
                "Interstitials are off, or LevelPlay is not initialized."));
        } else if (interstitialAd.isAdReady()) {
            fire("interstitialReady", null);
        } else if (!interstitialLoading) {
            interstitialLoading = true;
            interstitialAd.loadAd();
        }
    }

    /** Answers a request that came during the initialization. */
    private void loadRequestedInterstitial() {
        if (!interstitialRequested) return;
        interstitialRequested = false;
        loadInterstitial();
    }

    private void showInterstitial(String placement) {
        if (interstitialAd == null) {
            fire("interstitialShowFailed", error(ERROR_NOT_READY, "No interstitial is available."));
        } else if (placement.isEmpty()) {
            interstitialAd.showAd(cordova.getActivity());
        } else {
            interstitialAd.showAd(cordova.getActivity(), placement);
        }
    }

    private class InterstitialListener implements LevelPlayInterstitialAdListener {
        @Override
        public void onAdLoaded(LevelPlayAdInfo info) {
            main.post(() -> {
                interstitialLoading = false;
                fire("interstitialReady", null);
            });
        }

        @Override
        public void onAdLoadFailed(LevelPlayAdError error) {
            main.post(() -> {
                interstitialLoading = false;
                fire("interstitialLoadFailed", error(error.getErrorCode(), error.getErrorMessage()));
            });
        }

        @Override
        public void onAdDisplayed(LevelPlayAdInfo info) {
            main.post(() -> {
                fire("interstitialOpened", null);
                fire("interstitialShowSucceeded", null);
            });
        }

        @Override
        public void onAdDisplayFailed(LevelPlayAdError error, LevelPlayAdInfo info) {
            main.post(() -> fire("interstitialShowFailed",
                error(error.getErrorCode(), error.getErrorMessage())));
        }

        @Override
        public void onAdClicked(LevelPlayAdInfo info) {
            main.post(() -> fire("interstitialClicked", null));
        }

        @Override
        public void onAdClosed(LevelPlayAdInfo info) {
            main.post(() -> fire("interstitialClosed", null));
        }
    }

    // Banner

    private void createBanner(JSONArray args) throws JSONException {
        destroyBanner();

        String placement = optString(args, 0);
        bannerTop = args.getBoolean(1);
        LevelPlayAdSize size =
            bannerSize(args.getInt(2), args.optInt(3), args.optInt(4), args.getBoolean(6));
        bannerAutoShow = args.getBoolean(5);

        String id = bannerEnabled && initState == InitState.DONE
            ? adUnitId("LevelPlayBannerAdUnitId") : null;
        if (id == null) {
            fire("bannerLoadFailed", error(ERROR_NOT_READY,
                "Banners are off, or LevelPlay is not initialized."));
            return;
        }

        LevelPlayBannerAdView.Config.Builder config =
            new LevelPlayBannerAdView.Config.Builder().setAdSize(size);
        if (!placement.isEmpty()) config.setPlacementName(placement);

        LevelPlayBannerAdView view =
            new LevelPlayBannerAdView(cordova.getActivity(), id, config.build());
        view.setBannerListener(new BannerListener(view));
        bannerView = view;
        view.loadAd();
    }

    private LevelPlayAdSize bannerSize(int size, int width, int height, boolean adaptive) {
        if (adaptive || size == 3) {
            LevelPlayAdSize adaptiveSize =
                LevelPlayAdSize.createAdaptiveAdSize(cordova.getActivity());
            if (adaptiveSize != null) return adaptiveSize;
        }
        switch (size) {
            case 1:
                return LevelPlayAdSize.LARGE;
            case 2:
                return LevelPlayAdSize.MEDIUM_RECTANGLE;
            case 4:
                return LevelPlayAdSize.createCustomSize(width, height);
            default:
                return LevelPlayAdSize.BANNER;
        }
    }

    private void showBanner() {
        if (bannerView == null || !bannerLoaded || bannerShowing) return;

        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            (bannerTop ? Gravity.TOP : Gravity.BOTTOM) | Gravity.CENTER_HORIZONTAL);
        FrameLayout content = cordova.getActivity().findViewById(android.R.id.content);
        content.addView(bannerView, params);
        bannerShowing = true;

        if (!bannerOverlap) {
            float density = context().getResources().getDisplayMetrics().density;
            int height = Math.round(bannerView.getAdSize().getHeight() * density);
            setWebViewMargins(bannerTop
                ? new Rect(0, height, 0, 0) : new Rect(0, 0, 0, height));
        }
    }

    private void hideBanner() {
        if (!bannerShowing) return;
        bannerShowing = false;
        ((ViewGroup) bannerView.getParent()).removeView(bannerView);
        if (!bannerOverlap) setWebViewMargins(new Rect());
    }

    private void destroyBanner() {
        hideBanner();
        bannerLoaded = false;
        if (bannerView != null) {
            bannerView.destroy();
            bannerView = null;
        }
    }

    private void setWebViewMargins(Rect margins) {
        View view = webView.getView();
        if (view.getLayoutParams() instanceof ViewGroup.MarginLayoutParams) {
            ViewGroup.MarginLayoutParams params =
                (ViewGroup.MarginLayoutParams) view.getLayoutParams();
            params.setMargins(margins.left, margins.top, margins.right, margins.bottom);
            view.setLayoutParams(params);
        }
    }

    private class BannerListener implements LevelPlayBannerAdViewListener {
        private final LevelPlayBannerAdView view;

        BannerListener(LevelPlayBannerAdView view) {
            this.view = view;
        }

        /** Drops the callbacks of a banner that was destroyed or replaced. */
        private void post(Runnable action) {
            main.post(() -> {
                if (view == bannerView) action.run();
            });
        }

        @Override
        public void onAdLoaded(LevelPlayAdInfo info) {
            post(() -> {
                bannerLoaded = true;
                if (bannerAutoShow) showBanner();
                fire("bannerLoaded", null);
            });
        }

        @Override
        public void onAdLoadFailed(LevelPlayAdError error) {
            post(() -> fire("bannerLoadFailed",
                error(error.getErrorCode(), error.getErrorMessage())));
        }

        @Override
        public void onAdClicked(LevelPlayAdInfo info) {
            post(() -> fire("bannerClicked", null));
        }

        @Override
        public void onAdExpanded(LevelPlayAdInfo info) {
            post(() -> fire("bannerScreenPresented", null));
        }

        @Override
        public void onAdCollapsed(LevelPlayAdInfo info) {
            post(() -> fire("bannerScreenDismissed", null));
        }

        @Override
        public void onAdLeftApplication(LevelPlayAdInfo info) {
            post(() -> fire("bannerLeftApplication", null));
        }
    }

    // Helpers

    private Context context() {
        return cordova.getActivity().getApplicationContext();
    }

    private static long retryDelay(int failures) {
        return Math.min(RETRY_MAX_MS, RETRY_FIRST_MS << Math.min(failures, 10));
    }

    private static String optString(JSONArray args, int index) {
        return args.isNull(index) ? "" : args.optString(index);
    }

    private static String placement(LevelPlayAdInfo info) {
        String name = info == null ? null : info.getPlacementName();
        return name == null ? "" : name;
    }

    private static JSONObject capped(JSONArray args, boolean isCapped) throws JSONException {
        return new JSONObject()
            .put("isCapped", isCapped)
            .put("placementName", optString(args, 0));
    }

    private static JSONObject reward(LevelPlayReward reward, String placement) {
        return json(
            "placementName", placement,
            "rewardName", reward == null ? "" : reward.getName(),
            "rewardAmount", reward == null ? 0 : reward.getAmount());
    }

    private static JSONObject error(int code, String message) {
        return json("error", json("code", code, "message", message == null ? "" : message));
    }

    private static JSONObject json(Object... pairs) {
        JSONObject object = new JSONObject();
        try {
            for (int i = 0; i < pairs.length; i += 2) object.put((String) pairs[i], pairs[i + 1]);
        } catch (JSONException e) {
            throw new IllegalArgumentException(e);
        }
        return object;
    }

    /** Fires a window event. The fields of `data` become properties of the event. */
    private void fire(String event, JSONObject data) {
        String script = "cordova.fireWindowEvent('" + event + "'"
            + (data == null ? "" : ", " + data) + ");";
        webView.getEngine().evaluateJavascript(script, null);
    }
}
