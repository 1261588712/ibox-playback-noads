// iBox 广告解锁流程 Frida 侦察脚本（可选，用来验证/补充定位）
// 用法（越狱机 + frida 已装）：
//   frida -U -f com.super.tvbox -l ibox_probe.js --no-pause
// 或先用 ./build.sh 产出 dylib 注入，改用 dylib 自带的日志 Documents/ibox_noad.log

(function () {
  if (!ObjC.available) {
    console.log("[probe] ObjC unavailable");
    return;
  }

  function classNameOf(obj) {
    try { return new ObjC.Object(obj).$className; } catch (e) { return "?"; }
  }

  function hook(clsName, selName, cb) {
    try {
      var cls = ObjC.classes[clsName];
      if (!cls) { console.log("[probe] no class " + clsName); return; }
      var m = cls[selName];
      if (!m) { console.log("[probe] no method " + clsName + " " + selName); return; }
      Interceptor.attach(m.implementation, {
        onEnter: function (args) {
          try { cb.call(this, args, clsName, selName); }
          catch (e) { console.log("[probe] onEnter err " + e); }
        }
      });
      console.log("[probe] hooked " + clsName + " " + selName);
    } catch (e) {
      console.log("[probe] hook err " + clsName + " " + selName + ": " + e);
    }
  }

  // 1) 谁在用 BazyAdxRewardedAd，delegate 是谁
  hook("BazyAdxRewardedAd", "- fetchRewardedAd", function (args) {
    var ad = new ObjC.Object(args[0]);
    var del = null;
    try { del = ad.delegate(); } catch (e) {}
    console.log("[probe] fetchRewardedAd delegate=" + (del ? del.$className : "nil"));
  });

  hook("BazyAdxRewardedAd", "- showFromRootViewController:options:", function (args) {
    var ad = new ObjC.Object(args[0]);
    var del = null;
    try { del = ad.delegate(); } catch (e) {}
    console.log("[probe] showFromRootViewController delegate=" + (del ? del.$className : "nil"));
  });

  // 2) 紧盯应用侧控制器收到的真实奖励回调（模拟注入后应出现同样的日志）
  var controllers = [
    "_TtC6Player23AdRemovalViewController",
    "_TtC6Player19VideoViewController",
    "_TtC6Player20PlayerViewController",
    "_TtC6Player20ReadAdsViewCotroller",
    "_TtC6Player21MusicAdsViewCotroller",
    "_TtC6Player20BookAdsViewCotroller",
    "_TtC6Player26DownloadItemViewController",
    "_TtC6Player25ComicDetailViewController",
    "_TtC6Player24ReadDetailViewController",
    "_TtC6Player23PanFolderViewController"
  ];

  controllers.forEach(function (cn) {
    hook(cn, "- rewardedAdDidLoad:", function (args) {
      console.log("[probe] " + cn + " didLoad arg=" + classNameOf(args[2]));
    });
    hook(cn, "- rewardedAdDidReward:", function (args) {
      console.log("[probe] " + cn + " DID_REWARD arg=" + classNameOf(args[2]));
    });
    hook(cn, "- rewardedAdDidClose", function (args) {
      console.log("[probe] " + cn + " didClose");
    });
    hook(cn, "- rewardedAdDidFailToLoad:error:", function (args) {
      console.log("[probe] " + cn + " didFailToLoad");
    });
  });

  // 3) 倒出 NSUserDefaults 里看起来和广告/解锁相关的键，便于静态定位状态键
  try {
    var defs = ObjC.classes.NSUserDefaults.standardUserDefaults();
    var dict = defs.dictionaryRepresentation();
    var keys = dict.allKeys().toArray();
    var re = /(ad|vip|reward|unlock|free|watch|today|limit)/i;
    keys.forEach(function (k) {
      var ks = String(k);
      if (!re.test(ks)) return;
      try {
        var v = dict.objectForKey_(k);
        console.log("[probe] defaults " + ks + " = " + v);
      } catch (e) {}
    });
  } catch (e) {
    console.log("[probe] defaults dump failed: " + e);
  }

  console.log("[probe] ready");
})();
