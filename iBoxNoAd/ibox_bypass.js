// iBox 2.5.1 免编译验证脚本（Frida）
// 用法：frida -U -f com.super.tvbox -l ibox_bypass.js --no-pause
// 与 iBoxNoAd.dylib 等价的拦截逻辑：不真正播放广告，直接回调 rewardedAdDidLoad / rewardedAdDidReward / rewardedAdDidClose

(function () {
  if (!ObjC.available) {
    console.log("[bypass] ObjC unavailable");
    return;
  }

  function method(clsName, sel) {
    var c = ObjC.classes[clsName];
    if (!c) return null;
    try { return c[sel]; } catch (e) { return null; }
  }

  function install() {
    var cls = ObjC.classes["BazyAdxRewardedAd"];
    if (!cls) return false;
    var done = false;

    var fetch = method("BazyAdxRewardedAd", "- fetchRewardedAd");
    if (fetch) {
      Interceptor.replace(fetch.implementation, new NativeCallback(function (self, sel) {
        try {
          var ad = new ObjC.Object(self);
          var del = ad.delegate();
          console.log("[bypass] fetchRewardedAd delegate=" + (del ? del.$className : "nil"));
          setTimeout(function () {
            try {
              if (del && del.respondsToSelector_("rewardedAdDidLoad:")) del.rewardedAdDidLoad_(ad);
            } catch (e) { console.log("[bypass] didLoad err " + e); }
          }, 100);
        } catch (e) { console.log("[bypass] fetch err " + e); }
      }, "void", ["pointer", "pointer"]));
      console.log("[bypass] replaced fetchRewardedAd");
      done = true;
    }

    var show = method("BazyAdxRewardedAd", "- showFromRootViewController:options:");
    if (show) {
      Interceptor.replace(show.implementation, new NativeCallback(function (self, sel, vc, opts) {
        try {
          var ad = new ObjC.Object(self);
          var del = ad.delegate();
          console.log("[bypass] showRewarded delegate=" + (del ? del.$className : "nil"));
          setTimeout(function () {
            try {
              if (!del) return;
              if (del.respondsToSelector_("rewardedAdDidReward:")) del.rewardedAdDidReward_(ad);
              if (del.respondsToSelector_("rewardedAdDidClose")) del.rewardedAdDidClose();
            } catch (e) { console.log("[bypass] reward err " + e); }
          }, 150);
        } catch (e) { console.log("[bypass] show err " + e); }
      }, "void", ["pointer", "pointer", "pointer", "pointer"]));
      console.log("[bypass] replaced showFromRootViewController:options:");
      done = true;
    }

    var ready = method("BazyAdxRewardedAd", "- isAdReady");
    if (ready) {
      Interceptor.replace(ready.implementation, new NativeCallback(function (self, sel) {
        return 1;
      }, "bool", ["pointer", "pointer"]));
      console.log("[bypass] replaced isAdReady");
      done = true;
    }

    var fetchI = method("BazyAdxInterstitialAd", "- fetchInterstitialAd");
    if (fetchI) {
      Interceptor.replace(fetchI.implementation, new NativeCallback(function (self, sel) {}, "void", ["pointer", "pointer"]));
      console.log("[bypass] replaced fetchInterstitialAd");
    }
    var showI = method("BazyAdxInterstitialAd", "- showFromRootViewController:");
    if (showI) {
      Interceptor.replace(showI.implementation, new NativeCallback(function (self, sel, vc) {
        try {
          var ad = new ObjC.Object(self);
          var del = ad.delegate();
          setTimeout(function () {
            try {
              if (del && del.respondsToSelector_("interstitialAdDidClose")) del.interstitialAdDidClose();
            } catch (e) {}
          }, 100);
        } catch (e) {}
      }, "void", ["pointer", "pointer", "pointer"]));
      console.log("[bypass] replaced showFromRootViewController:");
    }

    return done;
  }

  var tries = 0;
  var timer = setInterval(function () {
    tries += 1;
    var ok = install();
    if (ok || tries > 60) clearInterval(timer);
  }, 500);
})();
