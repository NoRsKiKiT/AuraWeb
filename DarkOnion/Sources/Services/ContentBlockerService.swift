import Foundation
import WebKit

@MainActor
final class ContentBlockerService {
    static let shared = ContentBlockerService()
    private var cachedLists: [AdBlockMode: WKContentRuleList] = [:]

    private init() {}

    private var userBlocklist: WKContentRuleList?
    private var minerRuleList: WKContentRuleList?
    private var socialRuleList: WKContentRuleList?
    private var malwareRuleList: WKContentRuleList?
    private var inFlightRuleTasks: [String: Task<WKContentRuleList?, Never>] = [:]

    func cachedRuleList(mode: AdBlockMode) -> WKContentRuleList? {
        cachedLists[mode]
    }

    func cachedUserBlocklist() -> WKContentRuleList? {
        userBlocklist
    }

    func cachedMinerRuleList() -> WKContentRuleList? {
        minerRuleList
    }

    func cachedSocialRuleList() -> WKContentRuleList? {
        socialRuleList
    }

    func cachedMalwareRuleList() -> WKContentRuleList? {
        malwareRuleList
    }

    static var totalBuiltInDomains: Int {
        standardTrackerDomains.count
            + premiumAdAndAdultPopupDomains.count
            + cryptoMinerDomains.count
            + socialTrackerDomains.count
            + malwareAndScamDomains.count
    }

    private final class CompileOnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            finished = true
            return true
        }
    }

    private func awaitWithTimeout(
        task: Task<WKContentRuleList?, Never>,
        timeoutSeconds: TimeInterval
    ) async -> (list: WKContentRuleList?, timedOut: Bool) {
        await withCheckedContinuation { continuation in
            let once = CompileOnceFlag()
            Task { @MainActor in
                let value = await task.value
                if once.claim() {
                    continuation.resume(returning: (value, false))
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                if once.claim() {
                    continuation.resume(returning: (nil, true))
                }
            }
        }
    }

    private func deduplicatedCompile(
        identifier: String,
        timeoutSeconds: TimeInterval = 4.0,
        work: @escaping @MainActor () async -> WKContentRuleList?
    ) async -> WKContentRuleList? {
        let task: Task<WKContentRuleList?, Never>
        if let existing = inFlightRuleTasks[identifier] {
            task = existing
        } else {
            let created = Task<WKContentRuleList?, Never> { @MainActor in
                await work()
            }
            inFlightRuleTasks[identifier] = created
            task = created
        }
        let outcome = await awaitWithTimeout(task: task, timeoutSeconds: timeoutSeconds)
        if outcome.timedOut {
            task.cancel()
            if inFlightRuleTasks[identifier] == task {
                inFlightRuleTasks.removeValue(forKey: identifier)
            }
            TorManager.shared.appendLog("Aura Block: таймаут компиляции \(identifier) (>\(Int(timeoutSeconds))с), продолжаем без блокировки")
            return nil
        }
        if inFlightRuleTasks[identifier] == task {
            inFlightRuleTasks.removeValue(forKey: identifier)
        }
        return outcome.list
    }

    func loadRuleList(mode: AdBlockMode) async -> WKContentRuleList? {
        guard mode != .off else { return nil }
        if let existing = cachedLists[mode] { return existing }
        let identifier = "DarkOnionBlocker_\(mode.rawValue)_v5"
        return await deduplicatedCompile(identifier: identifier) { [weak self] in
            guard let store = WKContentRuleListStore.default() else { return nil }
            if let compiled = try? await store.contentRuleList(forIdentifier: identifier) {
                self?.cachedLists[mode] = compiled
                return compiled
            }
            guard let json = Self.buildRulesJSON(mode: mode) else { return nil }
            do {
                let compiled = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
                self?.cachedLists[mode] = compiled
                return compiled
            } catch {
                return nil
            }
        }
    }

    private static func domainBlockRules(domain: String, loadType: [String]? = nil) -> [[String: Any]] {
        let escaped = NSRegularExpression.escapedPattern(for: domain)
        let httpFilters = [
            "^https?://([^/]+\\.)?\(escaped)[:/?#]",
            "^https?://([^/]+\\.)?\(escaped)$"
        ]
        // Separate ws/wss rules because WebKit's WKContentRuleList regex compiler rejects (https?|wss?) alternation
        let wsFilters = [
            "^wss?://([^/]+\\.)?\(escaped)[:/?#]",
            "^wss?://([^/]+\\.)?\(escaped)$"
        ]
        var rules: [[String: Any]] = []
        for filter in httpFilters {
            var trigger: [String: Any] = ["url-filter": filter]
            if let loadType { trigger["load-type"] = loadType }
            rules.append(["trigger": trigger, "action": ["type": "block"]])
        }
        for filter in wsFilters {
            var trigger: [String: Any] = [
                "url-filter": filter,
                "resource-type": ["websocket"]
            ]
            if let loadType { trigger["load-type"] = loadType }
            rules.append(["trigger": trigger, "action": ["type": "block"]])
        }
        return rules
    }

    private func loadDomainRuleList(identifier: String, domains: [String]) async -> WKContentRuleList? {
        await deduplicatedCompile(identifier: identifier) {
            guard let store = WKContentRuleListStore.default() else { return nil }
            if let compiled = try? await store.contentRuleList(forIdentifier: identifier) {
                return compiled
            }
            let rules: [[String: Any]] = domains.flatMap { Self.domainBlockRules(domain: $0) }
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
        }
    }

    func loadMinerRuleList() async -> WKContentRuleList? {
        if let existing = minerRuleList { return existing }
        let compiled = await loadDomainRuleList(identifier: "DarkOnionCryptoMiners_v3", domains: Self.cryptoMinerDomains)
        minerRuleList = compiled
        return compiled
    }

    func loadSocialRuleList() async -> WKContentRuleList? {
        if let existing = socialRuleList { return existing }
        let compiled = await loadDomainRuleList(identifier: "DarkOnionSocial_v3", domains: Self.socialTrackerDomains)
        socialRuleList = compiled
        return compiled
    }

    func loadMalwareRuleList() async -> WKContentRuleList? {
        if let existing = malwareRuleList { return existing }
        let compiled = await loadDomainRuleList(identifier: "DarkOnionMalware_v3", domains: Self.malwareAndScamDomains)
        malwareRuleList = compiled
        return compiled
    }

    func reloadUserBlocklist(domains: [String]) async -> WKContentRuleList? {
        let identifier = "DarkOnionUserBlocklist_v3"
        let clean = domains.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }.sorted()
        let dedupeKey = "\(identifier):\(clean.joined(separator: ","))"
        return await deduplicatedCompile(identifier: dedupeKey) { [weak self] in
            guard let store = WKContentRuleListStore.default() else { return nil }
            guard !clean.isEmpty else {
                self?.userBlocklist = nil
                try? await store.removeContentRuleList(forIdentifier: identifier)
                return nil
            }
            let rules: [[String: Any]] = clean.flatMap { Self.domainBlockRules(domain: $0) }
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            do {
                let compiled = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
                self?.userBlocklist = compiled
                return compiled
            } catch {
                return nil
            }
        }
    }

    func forceRecompileAll(customDomains: [String]) async {
        cachedLists.removeAll()
        minerRuleList = nil
        socialRuleList = nil
        malwareRuleList = nil
        if let store = WKContentRuleListStore.default() {
            for oldID in [
                "DarkOnionBlocker_standard_v4", "DarkOnionBlocker_premium_v4",
                "DarkOnionBlocker_standard_v5", "DarkOnionBlocker_premium_v5",
                "DarkOnionCryptoMiners_v1", "DarkOnionSocial_v1", "DarkOnionMalware_v1",
                "DarkOnionCryptoMiners_v2", "DarkOnionSocial_v2", "DarkOnionMalware_v2",
                "DarkOnionCryptoMiners_v3", "DarkOnionSocial_v3", "DarkOnionMalware_v3",
                "DarkOnionUserBlocklist_v1", "DarkOnionUserBlocklist_v2", "DarkOnionUserBlocklist_v3"
            ] {
                try? await store.removeContentRuleList(forIdentifier: oldID)
            }
        }
        _ = await loadRuleList(mode: .standard)
        _ = await loadRuleList(mode: .premium)
        _ = await loadMinerRuleList()
        _ = await loadSocialRuleList()
        _ = await loadMalwareRuleList()
        _ = await reloadUserBlocklist(domains: customDomains)
    }

    static let standardTrackerDomains: [String] = [
        "doubleclick.net", "googlesyndication.com", "google-analytics.com", "googletagmanager.com",
        "googleadservices.com", "facebook.net", "connect.facebook.net", "scorecardresearch.com",
        "mc.yandex.ru", "an.yandex.ru", "top-fwz1.mail.ru", "counter.yadro.ru",
        "adservice.google.com", "adnxs.com", "taboola.com", "outbrain.com",
        "criteo.com", "criteo.net", "pubmatic.com", "rubiconproject.com",
        "openx.net", "casalemedia.com", "hotjar.com", "mixpanel.com",
        "amplitude.com", "segment.io", "sentry.io", "bugsnag.com",
        "fullstory.com", "clarity.ms", "tiktokv.com", "ads-twitter.com",
        "quantserve.com", "chartbeat.com", "newrelic.com", "nr-data.net",
        "adsrvr.org", "demdex.net", "krxd.net", "bluekai.com", "appsflyer.com", "adjust.com", "branch.io"
    ]

    static let cryptoMinerDomains: [String] = [
        "coinhive.com", "cryptoloot.pro", "coin-hive.com", "jsecoin.com", "minero.cc",
        "webminepool.com", "authedmine.com", "crypto-loot.com", "ppoi.org", "coinnebula.com",
        "minr.pw", "coinblind.com", "monerominer.rocks", "browsermine.com"
    ]

    static let socialTrackerDomains: [String] = [
        "analytics.tiktok.com", "business-api.tiktok.com", "tr.snapchat.com", "sc-static.net",
        "ct.pinterest.com", "log.pinterest.com", "px.ads.linkedin.com", "snap.licdn.com",
        "static.ads-twitter.com", "analytics.twitter.com", "platform.twitter.com",
        "pixel.reddit.com", "alb.reddit.com", "events.redditmedia.com",
        "stats.vk-portal.net", "tns-counter.ru", "ad.mail.ru", "mc.yandex.com",
        "static.addtoany.com", "s7.addthis.com", "platform-api.sharethis.com",
        "widgets.outbrain.com", "bat.bing.com", "cdn.onesignal.com", "onesignal.com"
    ]

    static let malwareAndScamDomains: [String] = [
        "pop-cash.com", "push-notifications.top", "fast-track-links.com", "click-redirect.biz",
        "win-prize-now.com", "your-iphone-infected.com", "security-alert-ios.com", "update-flash-player.org",
        "get-browser-update.net", "system-warning-apple.com", "cryptojack.io", "webminerpool.com",
        "monero-pool.net", "coinhave.com", "coinimp.com", "cloudcoins.co", "afminer.com",
        "ad-delivery.net", "adexchangecloud.com", "malvertise.net", "redirtop.com", "lnk-trk.com",
        "track-clicks.xyz", "go-redirect.top", "secure-redirect.click", "push-sub.com", "notix.io"
    ]

    static let thirdPartyOnlyPopupDomains: Set<String> = [
        "bongacams.com", "chaturbate.com", "stripchat.com", "cam4.com",
        "livejasmin.com", "jerkmate.com", "shorte.st", "ouo.io", "adf.ly"
    ]

    static let premiumAdAndAdultPopupDomains: [String] = [
        "popads.net", "popcash.net", "propellerads.com", "propellerclick.com", "propu.sh",
        "exoclick.com", "exosrv.com", "syndication.exosrv.com", "syndication.realsrv.com",
        "juicyads.com", "poweredby.jads.co", "jads.co", "trafficjunky.net", "trafficjunky.com",
        "trafficstars.com", "ero-advertising.com",
        "adsterra.com", "highrevenuegate.com", "highperformanceformat.com", "effectivegatecpm.com",
        "profitabledisplaynetwork.com", "profitableratecpm.com", "pl23143809.effectivegatecpm.com",
        "clickadu.com", "clickaine.com", "hilltopads.net", "hilltopads.com", "adcash.com",
        "plugrush.com", "bongacams.com", "chaturbate.com", "stripchat.com", "cam4.com",
        "livejasmin.com", "jerkmate.com", "adxpansion.com", "tsyndicate.com", "realsrv.com",
        "magsrv.com", "a.realsrv.com", "s.magsrv.com", "onclickads.net", "onclkds.com",
        "onclickalgo.com", "onclickmega.com", "onclicksuper.com", "go.onclasrv.com",
        "adskeeper.com", "mgid.com", "revcontent.com", "zergnet.com", "adtelligent.com",
        "cleverwebserver.com", "twinrdsrv.com", "bidgear.com", "pubfuture.com", "pushame.com",
        "dolohen.com", "deloton.com", "pushwhy.com", "whourl.com", "acscdn.com",
        "alwingulla.com", "ptgncdn.com", "popunder.net", "popunder.ru", "admaven.com",
        "ad-maven.com", "dwin1.com", "monetag.com", "pushground.com", "richads.com",
        "galaksion.com", "evadav.com", "rollerads.com", "kadam.net", "trafficforce.com",
        "trafficfactory.biz", "exdynsrv.com", "pemsrv.com", "optimizesrv.com", "opoxv.com",
        "betteradsystem.com", "syndicate.exosrv.com", "rtmark.net", "o333o.com", "iclickcdn.com",
        "clksite.com", "clkmon.com", "shorte.st", "ouo.io", "adf.ly", "adspyglass.com",
        "adtrue.com", "bidvertiser.com", "infolinks.com", "zeropark.com", "voluumtrk.com",
        "bemobtracks.com", "redtrack.io", "trackwill.com", "track.rutarget.ru", "betweendigital.com",
        "adfox.ru", "direct.yandex.ru", "yabs.yandex.ru", "adv.ru", "popunder.org", "vlitag.com",
        "doubleverify.com", "moatads.com", "amazon-adsystem.com", "media.net", "smartadserver.com",
        "yieldmo.com", "sharethrough.com", "teads.tv", "adform.net", "adcolony.com"
    ]

    static let suspiciousAdPathPatterns: [String] = [
        "popunder", "clickunder", "smartlink", "directlink", "preroll", "adserver",
        "zoneid=", "click_id=", "clickid=", "subid=", "ad_id=", "adid=", "pop_id=",
        "/afu.php", "/pop.php", "/pop.js", "/popunder.js", "/click.php", "/redirect.php",
        "/go.php?", "/out.php?", "/track/click", "/srv/redirect", "/c.php?z="
    ]

    static func isSuspiciousAdURL(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if !host.isEmpty && premiumAdAndAdultPopupDomains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "gif", "mp4", "m3u8", "webm", "ts", "m4s"].contains(ext) {
            return false
        }
        let full = url.absoluteString.lowercased()
        return suspiciousAdPathPatterns.contains(where: { full.contains($0) })
    }

    private static func buildRulesJSON(mode: AdBlockMode) -> String? {
        var rules: [[String: Any]] = []
        for domain in standardTrackerDomains {
            rules.append(contentsOf: domainBlockRules(domain: domain, loadType: ["third-party"]))
        }
        if mode == .premium {
            for domain in premiumAdAndAdultPopupDomains {
                let lt = thirdPartyOnlyPopupDomains.contains(domain) ? ["third-party"] : ["third-party", "first-party"]
                rules.append(contentsOf: domainBlockRules(domain: domain, loadType: lt))
            }
            let keywordFilters = [
                ".*popunder.*", ".*clickunder.*", ".*adserver.*", ".*coin-hive.*",
                ".*cryptonight.*", ".*preroll[-_]?ad.*", ".*vast[-_]?ad.*", ".*vpaid.*",
                ".*smartlink.*", ".*directlink.*", ".*afu\\.php.*", ".*click\\.php\\?zone.*"
            ]
            for kw in keywordFilters {
                rules.append([
                    "trigger": [
                        "url-filter": kw,
                        "resource-type": ["script", "popup", "raw", "document", "websocket"]
                    ],
                    "action": ["type": "block"]
                ])
            }
            rules.append([
                "trigger": ["url-filter": ".*"],
                "action": [
                    "type": "css-display-none",
                    "selector": ".ad-banner, .adsbox, .popunder, .adsbygoogle, [id^='google_ads_'], [id^='div-gpt-ad'], [class*='ad-container'], [class*='banner-ad'], [class*='sponsor-box'], [class*='sticky-ad'], [class*='floating-ad'], .exo-ipp, .tj-banner, .juicyads, .ad-overlay, .video-ad-overlay, .preroll-overlay, [data-ad-slot], [data-ad-zone], iframe[src*='exosrv'], iframe[src*='realsrv'], iframe[src*='magsrv'], iframe[src*='tsyndicate'], iframe[src*='juicyads'], iframe[src*='trafficjunky'], iframe[src*='adsterra']"
                ]
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Aura Block Anti-Redirect, Anti-Popunder & Click-Hijack Shield (documentStart, all frames!)
    static let antiRedirectScriptSource: String = #"""
    (function() {
      if (window.__darkOnionAntiRedirect) return;
      window.__darkOnionAntiRedirect = true;
      var origOpen = window.open;
      var origAnchorClick = HTMLAnchorElement.prototype.click;
      var lastTapAt = 0;
      var lastTapTarget = null;
      var adHosts = ['popads.net','popcash.net','propellerads.com','propellerclick.com','propu.sh','exoclick.com','exosrv.com','juicyads.com','jads.co','trafficjunky.net','trafficjunky.com','trafficstars.com','ero-advertising.com','adsterra.com','highrevenuegate.com','effectivegatecpm.com','profitableratecpm.com','clickadu.com','clickaine.com','hilltopads.net','hilltopads.com','adcash.com','plugrush.com','bongacams.com','chaturbate.com','stripchat.com','cam4.com','livejasmin.com','jerkmate.com','tsyndicate.com','realsrv.com','magsrv.com','onclickads.net','onclkds.com','onclickalgo.com','onclickmega.com','mgid.com','adskeeper.com','revcontent.com','acscdn.com','alwingulla.com','highperformanceformat.com','admaven.com','ad-maven.com','monetag.com','richads.com','galaksion.com','evadav.com','rollerads.com','kadam.net','exdynsrv.com','pemsrv.com','opoxv.com','adspyglass.com','zeropark.com','voluumtrk.com','clksite.com','clkmon.com','shorte.st','ouo.io','adf.ly','popunder.net','popunder.org','vlitag.com'];
      var badPaths = /popunder|clickunder|smartlink|directlink|adserver|zoneid=|click_id=|clickid=|subid=|\/afu\.php|\/pop\.php|\/pop\.js|\/click\.php|\/redirect\.php|\/out\.php\?|\/go\.php\?/i;
      function emitBlocked() {
        try { window.webkit.messageHandlers.darkOnionStats.postMessage({ redirect: 1 }); } catch(e) {}
      }
      function baseDomain(h) {
        if (!h) return '';
        var p = h.toLowerCase().split('.');
        return p.length <= 2 ? h.toLowerCase() : p.slice(-2).join('.');
      }
      function isAdURL(raw) {
        try {
          if (!raw || typeof raw !== 'string') return false;
          var u = new URL(raw, location.href);
          var h = (u.host || '').toLowerCase();
          for (var i = 0; i < adHosts.length; i++) {
            if (h === adHosts[i] || h.endsWith('.' + adHosts[i])) return true;
          }
          if (badPaths.test(u.href)) return true;
        } catch(e) {}
        return false;
      }
      function isCrossOrigin(raw) {
        try {
          var u = new URL(raw, location.href);
          if (!/^https?:$/i.test(u.protocol)) return false;
          return baseDomain(u.host) !== baseDomain(location.host);
        } catch(e) { return false; }
      }
      function fakeWin() {
        return { closed: true, close: function(){}, focus: function(){}, blur: function(){}, postMessage: function(){}, location: { href: '' } };
      }
      document.addEventListener('pointerdown', function(e) {
        lastTapAt = Date.now();
        lastTapTarget = e.target;
      }, true);
      document.addEventListener('touchstart', function(e) {
        lastTapAt = Date.now();
        lastTapTarget = e.target;
      }, { capture: true, passive: true });

      // 1) Block popup window.open hijacks (returns harmless stub so anti-adblockers don't loop)
      window.open = function(url, name, specs) {
        try {
          var raw = (url && typeof url === 'string') ? url : '';
          if (!raw || raw === 'about:blank' || isAdURL(raw) || /^javascript:|^data:|^blob:/i.test(raw)) {
            emitBlocked();
            return fakeWin();
          }
          var recentTap = (Date.now() - lastTapAt) < 900;
          var tapOnLink = lastTapTarget && lastTapTarget.closest && lastTapTarget.closest('a[href]');
          if (isCrossOrigin(raw) && (!recentTap || !tapOnLink)) {
            emitBlocked();
            return fakeWin();
          }
          if (isCrossOrigin(raw) && tapOnLink && tapOnLink.href && baseDomain(new URL(tapOnLink.href, location.href).host) !== baseDomain(new URL(raw, location.href).host)) {
            emitBlocked();
            return fakeWin();
          }
        } catch(e) { emitBlocked(); return fakeWin(); }
        return origOpen ? origOpen.apply(this, arguments) : fakeWin();
      };

      // 2) Block scripted synthetic anchor.click() opening cross-origin _blank ad tabs
      HTMLAnchorElement.prototype.click = function() {
        try {
          var tgt = (this.getAttribute('target') || '').toLowerCase();
          var href = this.getAttribute('href') || this.href || '';
          if (href && (isAdURL(href) || ((tgt === '_blank' || tgt === '_new') && isCrossOrigin(href) && !this.isConnected))) {
            emitBlocked();
            return;
          }
        } catch(e) {}
        return origAnchorClick.apply(this, arguments);
      };

      // 3) Capture-phase guard against invisible full-screen click-shield <a> & ad target="_blank" redirects
      document.addEventListener('click', function(e) {
        try {
          var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
          if (!a) return;
          var href = a.getAttribute('href') || a.href || '';
          if (!href || href.startsWith('#') || href.startsWith('javascript:')) return;
          if (isAdURL(href)) {
            e.preventDefault(); e.stopPropagation();
            if (e.stopImmediatePropagation) e.stopImmediatePropagation();
            emitBlocked();
            return;
          }
          var cs = window.getComputedStyle(a);
          var r = a.getBoundingClientRect();
          var isInvisibleOverlay = (parseFloat(cs.opacity || '1') < 0.08 && r.width > window.innerWidth * 0.45 && r.height > window.innerHeight * 0.35);
          if (isInvisibleOverlay && isCrossOrigin(href)) {
            e.preventDefault(); e.stopPropagation();
            if (e.stopImmediatePropagation) e.stopImmediatePropagation();
            try { a.remove(); } catch(err) {}
            emitBlocked();
            return;
          }
          var tgt = (a.getAttribute('target') || '').toLowerCase();
          if ((tgt === '_blank' || tgt === '_new') && isCrossOrigin(href) && (cs.position === 'fixed' || parseInt(cs.zIndex || '0', 10) > 999)) {
            e.preventDefault(); e.stopPropagation();
            if (e.stopImmediatePropagation) e.stopImmediatePropagation();
            emitBlocked();
            return;
          }
        } catch(e) {}
      }, true);

      // 4) Block sneaky cross-origin <meta http-equiv="refresh"> redirects & transparent click-hijack overlays
      var lastPurgeAt = 0;
      function purgeOverlays() {
        if (document.hidden) return;
        var now = Date.now();
        if (now - lastPurgeAt < 900) return;
        lastPurgeAt = now;
        try {
          var metas = document.querySelectorAll('meta[http-equiv="refresh" i]');
          for (var m = 0; m < metas.length; m++) {
            var content = metas[m].getAttribute('content') || '';
            var match = content.match(/url\s*=\s*['"]?([^'"]+)/i);
            if (match && match[1] && isCrossOrigin(match[1])) {
              metas[m].remove();
              emitBlocked();
            }
          }
          var nodes = document.querySelectorAll('div[style*="z-index"], a[style*="z-index"], div[onclick][style*="position"], div[style*="opacity: 0"], a[style*="opacity: 0"]');
          var limit = Math.min(nodes.length, 25);
          for (var i = 0; i < limit; i++) {
            var el = nodes[i];
            if (el.getAttribute && el.getAttribute('data-do-picker')) continue;
            var cs = window.getComputedStyle(el);
            var isTopLayer = (cs.position === 'fixed' || cs.position === 'absolute') && (parseInt(cs.zIndex || '0', 10) > 999 || parseFloat(cs.opacity || '1') < 0.05);
            if (isTopLayer) {
              var rect = el.getBoundingClientRect();
              if (rect.width > window.innerWidth * 0.60 && rect.height > window.innerHeight * 0.40 && (el.innerText || '').trim().length < 6 && !el.querySelector('video, img')) {
                el.remove();
                emitBlocked();
              }
            }
          }
        } catch(e) {}
      }
      setTimeout(purgeOverlays, 700);
      setTimeout(purgeOverlays, 2400);
      if (window.MutationObserver) {
        var purgeTimer = null;
        var mo = new MutationObserver(function() {
          if (purgeTimer || document.hidden) return;
          purgeTimer = setTimeout(function() { purgeTimer = null; purgeOverlays(); }, 1200);
        });
        if (document.documentElement) {
          mo.observe(document.documentElement, { childList: true, subtree: true });
        } else {
          document.addEventListener('DOMContentLoaded', function() {
            if (document.documentElement) mo.observe(document.documentElement, { childList: true, subtree: true });
          }, { once: true });
        }
      }
    })();
    """#

    // Safari-style Cookie Banner & Age-Gate Hider
    static func cookieBannerScriptSource(mode: CookieBannerMode) -> String {
        guard mode != .off else { return "" }
        let strictExtra = mode == .strict
            ? ", [class*='age-gate'], [id*='age-gate'], [class*='over18'], [id*='disclaimer-overlay'], [class*='modal-backdrop']"
            : ""
        return """
        (function() {
          if (window.__darkOnionCookieHide) return;
          window.__darkOnionCookieHide = true;
          var style = document.createElement('style');
          style.textContent = `
            #onetrust-consent-sdk, #CybotCookiebotDialog, .cc-window, .cookie-banner, .cookie-consent,
            [id*="cookie-banner"], [class*="cookie-banner"], [id*="gdpr"], [class*="gdpr"],
            [aria-label*="cookie" i], [aria-label*="consent" i]\(strictExtra) {
              display: none !important;
              visibility: hidden !important;
              pointer-events: none !important;
            }
            html.has-cookie-banner, body.cookie-modal-open, body.modal-open { overflow: auto !important; }
          `;
          (document.head || document.documentElement).appendChild(style);
        })();
        """
    }

    // Tiny unprivileged page-world probe that observes fetch/XHR media URLs without access to native messageHandlers
    static let streamUrlProbePageScriptSource: String = #"""
    (function() {
      if (window.__doStreamProbe) return;
      window.__doStreamProbe = true;
      var hintRe = /(\.mp4|\.m3u8|\.webm|\.mov|\.m4v|\/videoplayback|\/hls\/|\/manifest\.m3u8|\/master\.m3u8|\/get_file\/)/i;
      function emit(raw) {
        try {
          if (!raw || typeof raw !== 'string') return;
          var abs = new URL(raw, location.href).href;
          if (/^https?:\/\//i.test(abs) && hintRe.test(abs)) {
            window.dispatchEvent(new CustomEvent('__doMediaHint', { detail: abs }));
          }
        } catch(e) {}
      }
      var origFetch = window.fetch;
      if (typeof origFetch === 'function') {
        window.fetch = function(input) {
          try { emit(typeof input === 'string' ? input : (input && input.url ? input.url : '')); } catch(e) {}
          return origFetch.apply(this, arguments);
        };
      }
      var origOpen = XMLHttpRequest.prototype.open;
      if (typeof origOpen === 'function') {
        XMLHttpRequest.prototype.open = function(method, url) {
          try { emit(String(url || '')); } catch(e) {}
          return origOpen.apply(this, arguments);
        };
      }
    })();
    """#

    // In-Player Video Download Button & Exact Stream Binder (isolated defaultClient world)
    static let videoEnhancerScriptSource: String = #"""
    (function() {
      if (window.__darkOnionVideoHUD) return;
      window.__darkOnionVideoHUD = true;
      function notifyVideo(kind) {
        try { window.webkit.messageHandlers.darkOnionClient.postMessage(kind); } catch(e) {}
      }
      // Per-video exact binding (never mix sibling/recommended videos from the page!)
      var lastActiveVideo = null;
      var lastStreamByHint = [];
      var mediaExtRe = /\.(mp4|m3u8|webm|mov|m4v)(\?|$|#)/i;
      var streamHintRe = /(\.mp4|\.m3u8|\.webm|\.mov|\.m4v|\/videoplayback|\/hls\/|\/manifest\.m3u8|\/master\.m3u8|\/get_file\/)/i;
      var nonMediaRe = /\.(jpe?g|png|gif|webp|avif|svg|ico|css|js|mjs|woff2?|ttf|json|vtt|srt)(\?|$|#)/i;
      function isDirectMediaUrl(u) {
        return mediaExtRe.test(u || '');
      }
      function toHttpUrl(rawUrl) {
        try {
          if (!rawUrl || typeof rawUrl !== 'string') return null;
          var trimmed = rawUrl.trim();
          if (!trimmed || trimmed.indexOf('blob:') === 0 || trimmed.indexOf('data:') === 0 || trimmed.indexOf('javascript:') === 0) return null;
          var abs = new URL(trimmed, location.href).href;
          return /^https?:\/\//i.test(abs) ? abs : null;
        } catch(e) { return null; }
      }
      function normalizeMediaUrl(rawUrl, allowExtensionless) {
        var abs = toHttpUrl(rawUrl);
        if (!abs) return null;
        if (isDirectMediaUrl(abs)) return abs;
        if (allowExtensionless && !nonMediaRe.test(abs)) return abs;
        return null;
      }
      function rememberStreamUrl(rawUrl) {
        var abs = toHttpUrl(rawUrl);
        if (!abs || nonMediaRe.test(abs)) return;
        if (!streamHintRe.test(abs)) return;
        for (var i = lastStreamByHint.length - 1; i >= 0; i--) {
          if (lastStreamByHint[i] === abs) { lastStreamByHint.splice(i, 1); }
        }
        lastStreamByHint.push(abs);
        if (lastStreamByHint.length > 12) lastStreamByHint.shift();
      }
      function scanPerformanceResources() {
        var found = [];
        try {
          if (window.performance && performance.getEntriesByType) {
            var entries = performance.getEntriesByType('resource') || [];
            for (var i = entries.length - 1; i >= 0 && found.length < 10; i--) {
              var e = entries[i];
              var name = e && e.name ? e.name : '';
              if (!name || nonMediaRe.test(name)) continue;
              if (streamHintRe.test(name) || e.initiatorType === 'video' || e.initiatorType === 'media') {
                found.push(name);
              }
            }
          }
        } catch(e) {}
        return found;
      }
      function fileBaseTitle(urlStr) {
        try {
          var p = new URL(urlStr, location.href).pathname.split('/').pop() || '';
          p = decodeURIComponent(p.replace(/\.(mp4|m3u8|webm|mov|m4v)$/i, ''));
          p = p.replace(/[_-]+/g, ' ').trim();
          return (p.length >= 3 && p.length <= 80) ? p : '';
        } catch(e) { return ''; }
      }
      function extractTitle(video, primaryUrl) {
        try {
          var attrs = [video.getAttribute('title'), video.getAttribute('aria-label'), video.getAttribute('data-title')];
          for (var i = 0; i < attrs.length; i++) {
            var a = (attrs[i] || '').trim();
            if (a.length >= 2) return a.slice(0, 90);
          }
          var card = video.closest ? video.closest('article, [class*="video"], [class*="player"], [class*="card"], [class*="item"], section') : null;
          if (card) {
            var h = card.querySelector('h1, h2, h3, [class*="title"], [class*="caption"]');
            var ht = h ? (h.textContent || '').trim().replace(/\s+/g, ' ') : '';
            if (ht.length >= 2 && ht.length <= 100) return ht;
          }
          var pageH1 = document.querySelector('h1');
          var h1t = pageH1 ? (pageH1.textContent || '').trim().replace(/\s+/g, ' ') : '';
          if (h1t.length >= 2 && h1t.length <= 100) return h1t;
          if (primaryUrl) {
            var bt = fileBaseTitle(primaryUrl);
            if (bt) return bt;
          }
        } catch(e) {}
        return (document.title || location.hostname || 'Video').slice(0, 90);
      }
      function qualityHintFromEl(el, video) {
        var q = (el && (el.getAttribute('label') || el.getAttribute('data-quality') || el.getAttribute('data-res') || el.getAttribute('size'))) || '';
        if (q && /^\d+$/.test(q)) q = q + 'p';
        if (!q && video && video.videoHeight) q = video.videoHeight + 'p';
        return String(q || '').trim();
      }
      function extractVideoPayload(video) {
        if (!video) return null;
        var seen = {};
        var variants = [];
        function pushVar(rawUrl, hint, allowExtensionless) {
          var abs = normalizeMediaUrl(rawUrl, !!allowExtensionless);
          if (!abs || seen[abs]) return;
          seen[abs] = true;
          variants.push({ url: abs, hint: hint || '' });
        }
        // 1) Inspect THIS <video> element (direct src + common data-* attributes, allowing extensionless CDN URLs)
        var direct = video.currentSrc || video.src || video.getAttribute('src') || '';
        var ownHint = video.videoHeight ? (video.videoHeight + 'p') : qualityHintFromEl(video, video);
        pushVar(direct, ownHint, true);
        var dataAttrs = ['data-src', 'data-video-src', 'data-mp4', 'data-hls', 'data-file', 'data-url', 'data-hd-src', 'data-sd-src'];
        for (var d = 0; d < dataAttrs.length; d++) {
          var dv = video.getAttribute ? video.getAttribute(dataAttrs[d]) : null;
          if (dv) pushVar(dv, ownHint, true);
        }
        // 2) Inspect THIS <video>'s OWN child <source> tags
        if (video.querySelectorAll) {
          var srcs = video.querySelectorAll('source');
          for (var i = 0; i < srcs.length; i++) {
            var s = srcs[i];
            var rawS = s.src || s.getAttribute('src') || s.getAttribute('data-src') || '';
            pushVar(rawS, qualityHintFromEl(s, video), true);
          }
        }
        // 3) Fallback for MSE/blob players or JS-loaded players without DOM src
        if (variants.length === 0) {
          var candidates = [];
          for (var k = lastStreamByHint.length - 1; k >= 0; k--) candidates.push(lastStreamByHint[k]);
          var perfHits = scanPerformanceResources();
          for (var p = 0; p < perfHits.length; p++) candidates.push(perfHits[p]);
          if (candidates.length > 0) {
            var best = candidates[0];
            for (var m = 0; m < candidates.length; m++) {
              if (/\.m3u8(\?|$|#)/i.test(candidates[m])) { best = candidates[m]; break; }
            }
            pushVar(best, ownHint, true);
          }
        }
        if (variants.length === 0) return null;
        var primary = variants[0];
        var title = extractTitle(video, primary.url);
        return {
          url: primary.url,
          title: title,
          host: location.hostname || '',
          hint: primary.hint || ownHint || '',
          variants: variants
        };
      }
      function scoreVideo(v) {
        var r = v.getBoundingClientRect();
        if (r.width < 120 || r.height < 80) return -1;
        var visW = Math.max(0, Math.min(r.right, window.innerWidth) - Math.max(r.left, 0));
        var visH = Math.max(0, Math.min(r.bottom, window.innerHeight) - Math.max(r.top, 0));
        var area = visW * visH;
        if (!v.paused && !v.ended) area += 10000000;
        if (v === lastActiveVideo) area += 500000;
        return area;
      }
      function pickActiveVideoElement() {
        if (lastActiveVideo && lastActiveVideo.isConnected && !lastActiveVideo.paused && !lastActiveVideo.ended) {
          return lastActiveVideo;
        }
        var vs = document.querySelectorAll('video');
        var best = null, bestScore = -1;
        for (var i = 0; i < vs.length; i++) {
          var sc = scoreVideo(vs[i]);
          if (sc > bestScore) { bestScore = sc; best = vs[i]; }
        }
        return best || (lastActiveVideo && lastActiveVideo.isConnected ? lastActiveVideo : null);
      }
      window.__darkOnionPickActiveVideo = function() {
        var v = pickActiveVideoElement();
        var payload = extractVideoPayload(v);
        notifyVideo({ openVideoDownloader: true, selectedVideo: payload });
        return !!payload;
      };
      // On-demand fallback stream scanner (only when user taps "Find streams on page")
      window.__darkOnionListAllVideos = function() {
        var seen = {};
        var results = [];
        function add(rawUrl, title, hint) {
          var abs = toHttpUrl(rawUrl);
          if (!abs || nonMediaRe.test(abs) || seen[abs]) return;
          seen[abs] = true;
          results.push({ url: abs, title: (title || document.title || location.hostname || 'Video').slice(0, 90), host: location.hostname || '', hint: hint || '' });
        }
        var vs = document.querySelectorAll('video');
        for (var i = 0; i < vs.length; i++) {
          var p = extractVideoPayload(vs[i]);
          if (p && p.variants) {
            for (var j = 0; j < p.variants.length; j++) add(p.variants[j].url, p.title, p.variants[j].hint);
          }
        }
        for (var k = lastStreamByHint.length - 1; k >= 0; k--) {
          add(lastStreamByHint[k], fileBaseTitle(lastStreamByHint[k]) || document.title, '');
        }
        var perf = scanPerformanceResources();
        for (var q = 0; q < perf.length; q++) {
          add(perf[q], fileBaseTitle(perf[q]) || document.title, '');
        }
        var anchors = document.querySelectorAll('a[href*=".mp4"], a[href*=".m3u8"], a[href*=".webm"], a[href*=".mov"]');
        for (var a = 0; a < anchors.length && results.length < 20; a++) {
          add(anchors[a].href, (anchors[a].textContent || '').trim() || fileBaseTitle(anchors[a].href), '');
        }
        notifyVideo({ allVideoStreams: results.slice(0, 20) });
        return results.length;
      };
      function scanVideos() {
        if (!document.querySelectorAll) return;
        var videos = document.querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
          attachPlayerButton(videos[i]);
        }
      }
      window.__darkOnionScanVideos = scanVideos;
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', scanVideos, { once: true });
      }
      setTimeout(scanVideos, 800);
      setTimeout(scanVideos, 2400);
      // Lightweight throttled observer for SPA video players
      var pendingScan = null;
      function attachObserver() {
        if (!window.MutationObserver || !document.documentElement) return;
        var mo = new MutationObserver(function(muts) {
          for (var i = 0; i < muts.length; i++) {
            var added = muts[i].addedNodes;
            if (!added || !added.length) continue;
            for (var j = 0; j < added.length; j++) {
              var n = added[j];
              if (n.nodeType === 1 && (n.tagName === 'VIDEO' || (n.querySelector && n.querySelector('video')))) {
                if (!pendingScan) {
                  pendingScan = setTimeout(function() { pendingScan = null; scanVideos(); }, 700);
                }
                return;
              }
            }
          }
        });
        mo.observe(document.documentElement, { childList: true, subtree: true });
      }
      if (document.documentElement) attachObserver();
      else document.addEventListener('DOMContentLoaded', attachObserver, { once: true });

      window.addEventListener('__doMediaHint', function(e) {
        try {
          if (e && typeof e.detail === 'string') rememberStreamUrl(e.detail);
        } catch(err) {}
      }, false);
      document.addEventListener('play', function(e) {
        if (e.target && e.target.tagName === 'VIDEO') {
          lastActiveVideo = e.target;
          attachPlayerButton(e.target);
        }
      }, true);
      document.addEventListener('loadedmetadata', function(e) {
        if (e.target && e.target.tagName === 'VIDEO') {
          attachPlayerButton(e.target);
        }
      }, true);
      function attachPlayerButton(video) {
        try {
          if (!video || video.__doHasDlBtn) return;
          var host = video.parentElement;
          if (!host || host.querySelector('.__do-dl-btn')) return;
          var rect = video.getBoundingClientRect();
          if (rect.width < 140 || rect.height < 90) return;
          video.__doHasDlBtn = true;
          if (window.getComputedStyle(host).position === 'static') host.style.position = 'relative';
          var btn = document.createElement('button');
          btn.type = 'button';
          btn.className = '__do-dl-btn';
          btn.setAttribute('aria-label', 'Download video');
          btn.style.cssText = 'position:absolute;top:10px;right:10px;z-index:2147483000;width:34px;height:34px;border-radius:17px;border:0.75px solid rgba(255,255,255,0.24);background:rgba(16,16,20,0.68);backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);display:flex;align-items:center;justify-content:center;padding:0;cursor:pointer;opacity:0.90;';
          var svgNS = 'http://www.w3.org/2000/svg';
          var svg = document.createElementNS(svgNS, 'svg');
          svg.setAttribute('width', '17'); svg.setAttribute('height', '17'); svg.setAttribute('viewBox', '0 0 24 24'); svg.setAttribute('fill', 'none');
          var path = document.createElementNS(svgNS, 'path');
          path.setAttribute('d', 'M12 4.5v10.5M7.8 11.2l4.2 4.2 4.2-4.2M5.5 19.2h13');
          path.setAttribute('stroke', '#FFFFFF'); path.setAttribute('stroke-width', '2');
          path.setAttribute('stroke-linecap', 'round'); path.setAttribute('stroke-linejoin', 'round');
          svg.appendChild(path);
          btn.appendChild(svg);
          btn.addEventListener('click', function(ev) {
            ev.preventDefault();
            ev.stopPropagation();
            lastActiveVideo = video;
            var payload = extractVideoPayload(video);
            notifyVideo({ openVideoDownloader: true, selectedVideo: payload });
          }, true);
          host.appendChild(btn);
        } catch(e) {}
      }
      function findBestPiPVideo() {
        var vs = document.querySelectorAll ? document.querySelectorAll('video') : [];
        for (var i = 0; i < vs.length; i++) {
          if (!vs[i].paused && !vs[i].ended && vs[i].readyState >= 2) return vs[i];
        }
        if (lastActiveVideo && lastActiveVideo.isConnected && lastActiveVideo.readyState >= 1) return lastActiveVideo;
        return vs.length ? vs[0] : null;
      }
      function findBestMediaElement() {
        var vs = document.querySelectorAll ? document.querySelectorAll('video, audio') : [];
        for (var i = 0; i < vs.length; i++) {
          if (!vs[i].paused && !vs[i].ended) return vs[i];
        }
        if (lastActiveVideo && lastActiveVideo.isConnected) return lastActiveVideo;
        return vs.length ? vs[0] : null;
      }
      function emitMediaState(el) {
        try {
          if (!el) return;
          var t = (document.title || location.hostname || 'Aura Web').trim();
          var host = location.hostname || '';
          var dur = isFinite(el.duration) ? el.duration : 0;
          var cur = isFinite(el.currentTime) ? el.currentTime : 0;
          notifyVideo({ mediaPlaybackState: { playing: !el.paused && !el.ended, title: t, host: host, duration: dur, currentTime: cur } });
        } catch(e) {}
      }
      var lastMediaEmit = 0;
      document.addEventListener('timeupdate', function(e) {
        var tag = e.target && e.target.tagName;
        if (tag !== 'VIDEO' && tag !== 'AUDIO') return;
        var now = Date.now();
        if (now - lastMediaEmit < 1200) return;
        lastMediaEmit = now;
        emitMediaState(e.target);
      }, true);
      document.addEventListener('pause', function(e) {
        var tag = e.target && e.target.tagName;
        if (tag === 'VIDEO' || tag === 'AUDIO') emitMediaState(e.target);
      }, true);
      document.addEventListener('ended', function(e) {
        var tag = e.target && e.target.tagName;
        if (tag === 'VIDEO' || tag === 'AUDIO') emitMediaState(e.target);
      }, true);
      function enablePiPAttrs(video) {
        try {
          video.disablePictureInPicture = false;
          video.setAttribute('playsinline', '');
          video.setAttribute('webkit-playsinline', '');
          video.setAttribute('autopictureinpicture', '');
        } catch(e) {}
      }
      window.__darkOnionSeek = function(delta) {
        var m = findBestMediaElement();
        if (!m) return false;
        try { m.currentTime = Math.max(0, (m.currentTime || 0) + (delta || 0)); emitMediaState(m); return true; } catch(e) { return false; }
      };
      window.__darkOnionMediaSeekTo = function(sec) {
        var m = findBestMediaElement();
        if (!m) return false;
        try { m.currentTime = Math.max(0, sec || 0); emitMediaState(m); return true; } catch(e) { return false; }
      };
      window.__darkOnionSetSpeed = function(rate) {
        var m = findBestMediaElement();
        if (!m) return false;
        try { m.playbackRate = Math.max(0.25, Math.min(4.0, rate || 1.0)); return true; } catch(e) { return false; }
      };
      window.__darkOnionMediaPlay = function() {
        var m = findBestMediaElement();
        if (!m) return false;
        try { var p = m.play(); if (p && p.catch) p.catch(function(){}); emitMediaState(m); return true; } catch(e) { return false; }
      };
      window.__darkOnionMediaPause = function() {
        var m = findBestMediaElement();
        if (!m) return false;
        try { m.pause(); emitMediaState(m); return true; } catch(e) { return false; }
      };
      window.__darkOnionMediaToggle = function() {
        var m = findBestMediaElement();
        if (!m) return false;
        try {
          if (m.paused) { var p = m.play(); if (p && p.catch) p.catch(function(){}); }
          else { m.pause(); }
          emitMediaState(m);
          return true;
        } catch(e) { return false; }
      };
      window.__darkOnionTogglePiP = function() {
        var v = findBestPiPVideo();
        if (!v) return false;
        enablePiPAttrs(v);
        try {
          if (typeof v.webkitSetPresentationMode === 'function') {
            var next = v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture';
            v.webkitSetPresentationMode(next);
            return true;
          }
          if (document.pictureInPictureElement) {
            document.exitPictureInPicture();
            return true;
          }
          if (typeof v.requestPictureInPicture === 'function') {
            v.requestPictureInPicture().catch(function(){});
            return true;
          }
        } catch(e) {}
        return false;
      };
      window.__darkOnionEnterPiPIfPlaying = function() {
        var vs = document.querySelectorAll ? document.querySelectorAll('video') : [];
        var v = null;
        for (var i = 0; i < vs.length; i++) {
          if (!vs[i].paused && !vs[i].ended && vs[i].readyState >= 2) { v = vs[i]; break; }
        }
        if (!v) return false;
        enablePiPAttrs(v);
        function keepPlaying() {
          try { if (v.paused && !v.ended) { var p = v.play(); if (p && p.catch) p.catch(function(){}); } } catch(e) {}
        }
        try {
          if (typeof v.webkitSetPresentationMode === 'function' && v.webkitPresentationMode !== 'picture-in-picture') {
            v.webkitSetPresentationMode('picture-in-picture');
            setTimeout(keepPlaying, 120);
            setTimeout(keepPlaying, 400);
            return true;
          }
          if (!document.pictureInPictureElement && typeof v.requestPictureInPicture === 'function') {
            v.requestPictureInPicture().then(keepPlaying).catch(function(){});
            return true;
          }
        } catch(e) {}
        return false;
      };
      document.addEventListener('playing', function(e) {
        if (e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
          if (e.target.tagName === 'VIDEO') {
            lastActiveVideo = e.target;
            enablePiPAttrs(e.target);
            attachPlayerButton(e.target);
          }
          emitMediaState(e.target);
        }
      }, true);
    })();
    """#

    // WebRTC STUN IP-leak guard (prevents exposing real IP even over VPN/Tor)
    static let blockWebRTCScriptSource: String = #"""
    (function() {
      if (window.__doWebRTCBlocked) return;
      window.__doWebRTCBlocked = true;
      var noop = function() { return Promise.reject(new DOMException('WebRTC blocked', 'NotAllowedError')); };
      var emptyList = function() { return Promise.resolve([]); };
      try {
        ['RTCPeerConnection', 'webkitRTCPeerConnection', 'mozRTCPeerConnection',
         'RTCSessionDescription', 'RTCIceCandidate', 'RTCDataChannel'].forEach(function(name) {
          try {
            Object.defineProperty(window, name, { value: undefined, configurable: false, writable: false });
          } catch(e) {
            try { Object.defineProperty(window, name, { value: undefined, configurable: true, writable: false }); } catch(e2) {}
          }
        });
        if (navigator.mediaDevices) {
          if (navigator.mediaDevices.getUserMedia) {
            navigator.mediaDevices.getUserMedia = noop;
          }
          if (navigator.mediaDevices.getDisplayMedia) {
            navigator.mediaDevices.getDisplayMedia = noop;
          }
          if (navigator.mediaDevices.enumerateDevices) {
            navigator.mediaDevices.enumerateDevices = emptyList;
          }
        }
      } catch(e) {}
    })();
    """#

    // Defense-in-depth page-world hardening for Tor / Kill-Switch sessions (WebTransport & WebAuthn)
    static let torHardeningPageScriptSource: String = #"""
    (function() {
      if (window.__doTorHardened) return;
      window.__doTorHardened = true;
      var deny = function() { return Promise.reject(new DOMException('Blocked in Tor mode', 'NotAllowedError')); };
      try {
        if ('WebTransport' in window) {
          Object.defineProperty(window, 'WebTransport', { value: undefined, configurable: false, writable: false });
        }
      } catch(e) {}
      try {
        if ('PublicKeyCredential' in window) {
          Object.defineProperty(window, 'PublicKeyCredential', { value: undefined, configurable: false, writable: false });
        }
      } catch(e) {}
      try {
        if (navigator.credentials) {
          if (navigator.credentials.get) navigator.credentials.get = deny;
          if (navigator.credentials.create) navigator.credentials.create = deny;
        }
      } catch(e) {}
    })();
    """#

    // Isolated-world DNS prefetch / preconnect / prerender blocker
    static let dnsPrefetchBlockScriptSource: String = #"""
    (function() {
      if (window.__doDNSPrefetchBlocked) return;
      window.__doDNSPrefetchBlocked = true;
      try {
        var meta = document.createElement('meta');
        meta.setAttribute('http-equiv', 'x-dns-prefetch-control');
        meta.setAttribute('content', 'off');
        var root = document.head || document.documentElement;
        if (root) root.insertBefore(meta, root.firstChild);
      } catch(e) {}
      function stripHint(el) {
        if (!el || el.tagName !== 'LINK') return;
        var rel = (el.getAttribute('rel') || '').toLowerCase();
        if (rel.indexOf('dns-prefetch') !== -1 || rel.indexOf('preconnect') !== -1 || rel.indexOf('prerender') !== -1 || rel.indexOf('prefetch') !== -1) {
          if (el.parentNode) el.parentNode.removeChild(el);
        }
      }
      function stripAll() {
        try {
          var links = document.querySelectorAll('link[rel]');
          for (var i = 0; i < links.length; i++) stripHint(links[i]);
        } catch(e) {}
      }
      stripAll();
      if (window.MutationObserver) {
        try {
          var obs = new MutationObserver(function(muts) {
            for (var i = 0; i < muts.length; i++) {
              var added = muts[i].addedNodes;
              for (var j = 0; j < added.length; j++) {
                var n = added[j];
                if (n.nodeType !== 1) continue;
                if (n.tagName === 'LINK') stripHint(n);
                else if (n.querySelectorAll) {
                  var inner = n.querySelectorAll('link[rel]');
                  for (var k = 0; k < inner.length; k++) stripHint(inner[k]);
                }
              }
            }
          });
          obs.observe(document.documentElement, { childList: true, subtree: true });
        } catch(e) {}
      }
    })();
    """#

    // Safari-style Fast/Accurate Webpage + Live Comic-Scroll Image Translator
    static func livePageTranslateScriptSource(target: String = "ru", accurate: Bool = true) -> String {
        let allowed = ["ru", "en", "uk", "de", "es"]
        let safeTarget = allowed.contains(target) ? target : "ru"
        let codeUpper = safeTarget.uppercased()
        let accurateFlag = accurate ? "true" : "false"
        let maxCanvasW = accurate ? 1600 : 880
        let jpegQuality = accurate ? "0.85" : "0.62"
        let maxDataLen = accurate ? 1400000 : 420000
        return #"""
        (function() {
          var targetLang = "\#(safeTarget)";
          var codeLabel = "\#(codeUpper)";
          var isAccurate = \#(accurateFlag);
          var maxCanvasW = \#(maxCanvasW);
          var jpegQuality = \#(jpegQuality);
          var maxDataLen = \#(maxDataLen);
          if (window.__doTranslateActive) {
            var prevLang = window.__doTranslateLang || '';
            window.__doRestoreOriginal && window.__doRestoreOriginal(prevLang === targetLang);
            if (prevLang === targetLang) return 'restored';
          }
          window.__doTranslateActive = true;
          window.__doTranslateLang = targetLang;
          var mySession = (window.__doTranslateSession = (window.__doTranslateSession || 0) + 1);
          window.__doOrigTextNodes = [];
          window.__doSeenNodes = new WeakSet();
          window.__doObservedImgs = new WeakSet();
          window.__doTranslatedImgs = new Set();
          window.__doOverlayByImg = new Map();
          window.__doWaitingImgs = new WeakSet();
          window.__doLastHref = location.href;
          window.__doTextBatchSeq = 0;
          window.__doPendingBatches = 0;
          window.__doBatchMap = {};

          function notify(payload) {
            try { window.webkit.messageHandlers.darkOnionClient.postMessage(payload); } catch(e) {}
          }

          function isImgOnScreen(img) {
            if (!img || !img.isConnected) return false;
            var r = img.getBoundingClientRect();
            if (r.width < 110 || r.height < 80) return false;
            var vh = window.innerHeight || 844;
            var vw = window.innerWidth || 390;
            return (r.bottom > -120 && r.top < vh + 120 && r.right > -48 && r.left < vw + 48);
          }

          function positionLayer(layer, img, host) {
            var imgRect = img.getBoundingClientRect();
            var hostRect = host.getBoundingClientRect();
            var w = imgRect.width || img.offsetWidth;
            var h = imgRect.height || img.offsetHeight;
            if (w < 110 || h < 80) return false;
            var top = (imgRect.top - hostRect.top) + (host.scrollTop || 0);
            var left = (imgRect.left - hostRect.left) + (host.scrollLeft || 0);
            layer.style.top = top.toFixed(1) + 'px';
            layer.style.left = left.toFixed(1) + 'px';
            layer.style.width = w.toFixed(1) + 'px';
            layer.style.height = h.toFixed(1) + 'px';
            return { w: w, h: h };
          }

          function removeOverlayElement(layer) {
            if (!layer) return;
            var src = layer.getAttribute('data-src') || '';
            var owner = layer.__doOwnerImg || null;
            if (owner && window.__doOverlayByImg && window.__doOverlayByImg.get(owner) === layer) {
              window.__doOverlayByImg.delete(owner);
            }
            if (layer.parentNode) layer.parentNode.removeChild(layer);
            if (src && window.__doTranslatedImgs) {
              var stillActive = false;
              var all = document.querySelectorAll('.__do-ocr-layer');
              for (var i = 0; i < all.length; i++) {
                if (all[i].getAttribute('data-src') === src) { stillActive = true; break; }
              }
              if (!stillActive) window.__doTranslatedImgs.delete(src);
            }
          }

          function clearOverlayForImg(img) {
            if (!img) return;
            if (window.__doOverlayByImg && window.__doOverlayByImg.has(img)) {
              removeOverlayElement(window.__doOverlayByImg.get(img));
            }
          }

          function removeAllOverlays() {
            var layers = document.querySelectorAll('.__do-ocr-layer');
            for (var i = layers.length - 1; i >= 0; i--) {
              if (layers[i].parentNode) layers[i].parentNode.removeChild(layers[i]);
            }
            if (window.__doOverlayByImg) window.__doOverlayByImg.clear();
            if (window.__doTranslatedImgs) window.__doTranslatedImgs.clear();
          }

          function pruneStaleOverlays() {
            var layers = document.querySelectorAll('.__do-ocr-layer');
            for (var i = layers.length - 1; i >= 0; i--) {
              var layer = layers[i];
              var owner = layer.__doOwnerImg || null;
              var host = layer.parentElement || null;
              var layerSrc = layer.getAttribute('data-src') || '';
              var ownerSrc = owner ? (owner.currentSrc || owner.src || '') : '';
              if (!owner || !host || !owner.isConnected || !layerSrc || ownerSrc !== layerSrc || !isImgOnScreen(owner)) {
                removeOverlayElement(layer);
                continue;
              }
              if (!positionLayer(layer, owner, host)) {
                removeOverlayElement(layer);
              }
            }
          }

          window.__doApplyTextBatch = function(batchId, translatedArray) {
            if (!window.__doTranslateActive || window.__doTranslateSession !== mySession) return;
            var nodes = window.__doBatchMap[batchId];
            if (nodes && translatedArray) {
              for (var i = 0; i < nodes.length && i < translatedArray.length; i++) {
                var tr = translatedArray[i];
                var targetNode = nodes[i];
                if (!targetNode || !tr) continue;
                if (targetNode.__isBlockRef && targetNode.first) {
                  targetNode.first.nodeValue = tr;
                  for (var ri = 0; ri < targetNode.rest.length; ri++) {
                    targetNode.rest[ri].node.nodeValue = '';
                  }
                } else {
                  targetNode.nodeValue = tr;
                }
              }
            }
            delete window.__doBatchMap[batchId];
            window.__doPendingBatches = Math.max(0, (window.__doPendingBatches || 1) - 1);
          };

          window.__doApplyImageOverlay = function(imgUrl, blocks) {
            if (!window.__doTranslateActive || window.__doTranslateSession !== mySession || !blocks || !blocks.length) return;
            if (location.href !== window.__doLastHref) {
              window.__doLastHref = location.href;
              removeAllOverlays();
              return;
            }
            pruneStaleOverlays();
            var imgs = document.querySelectorAll('img');
            var applied = false;
            for (var i = 0; i < imgs.length; i++) {
              var img = imgs[i];
              var src = img.currentSrc || img.src || '';
              if (src !== imgUrl) continue;
              if (!isImgOnScreen(img)) {
                clearOverlayForImg(img);
                continue;
              }
              var host = img.parentElement;
              if (!host) continue;
              var hostPos = window.getComputedStyle(host).position;
              if (hostPos === 'static') host.style.position = 'relative';
              clearOverlayForImg(img);
              var existing = host.querySelectorAll('.__do-ocr-layer');
              for (var k = existing.length - 1; k >= 0; k--) {
                var ex = existing[k];
                var exOwner = ex.__doOwnerImg || null;
                var exSrc = ex.getAttribute('data-src') || '';
                if (!exOwner || exOwner === img || !exOwner.isConnected || (exOwner.currentSrc || exOwner.src || '') !== exSrc || !isImgOnScreen(exOwner)) {
                  removeOverlayElement(ex);
                }
              }
              var layer = document.createElement('div');
              layer.className = '__do-ocr-layer';
              layer.setAttribute('data-src', imgUrl);
              layer.__doOwnerImg = img;
              layer.style.cssText = 'position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;overflow:hidden;z-index:2147482000;box-sizing:border-box;';
              var dims = positionLayer(layer, img, host);
              if (!dims) continue;
              var w = dims.w;
              var h = dims.h;

              // Two-layer stack: ALL bubble masks render strictly BELOW ALL text spans
              var bgLayer = document.createElement('div');
              bgLayer.style.cssText = 'position:absolute;inset:0;pointer-events:none;z-index:1;';
              var textLayer = document.createElement('div');
              textLayer.style.cssText = 'position:absolute;inset:0;pointer-events:none;z-index:2;';
              layer.appendChild(bgLayer);
              layer.appendChild(textLayer);

              var cleanBlocks = [];
              var sortedBlocks = blocks.slice().sort(function(a, b) {
                return (b.w * b.h) - (a.w * a.h);
              });
              for (var s = 0; s < sortedBlocks.length; s++) {
                var cand = sortedBlocks[s];
                if (!cand || !cand.t) continue;
                var overlaps = false;
                for (var c = 0; c < cleanBlocks.length; c++) {
                  var prev = cleanBlocks[c];
                  var ix = Math.max(0, Math.min(cand.x + cand.w, prev.x + prev.w) - Math.max(cand.x, prev.x));
                  var iy = Math.max(0, Math.min(cand.y + cand.h, prev.y + prev.h) - Math.max(cand.y, prev.y));
                  var inter = ix * iy;
                  var minArea = Math.max(0.0001, Math.min(cand.w * cand.h, prev.w * prev.h));
                  if (inter / minArea > 0.62) { overlaps = true; break; }
                }
                if (!overlaps) cleanBlocks.push(cand);
              }
              var fontFloor = 5.0;
              host.appendChild(layer);
              for (var j = 0; j < cleanBlocks.length; j++) {
                var b = cleanBlocks[j];
                var isFloating = !!b.fl;
                var padX = isFloating ? 0.008 : Math.max(0.009, b.w * 0.06);
                var padY = isFloating ? 0.006 : Math.max(0.007, b.h * 0.06);
                var maskX = Math.max(1, (b.x - padX) * w);
                var maskY = Math.max(1, (b.y - padY) * h);
                var maskW = Math.max(12, Math.min(w - maskX - 1, (b.w + padX * 2) * w));
                var maskH = Math.max(12, Math.min(h - maskY - 1, (b.h + padY * 2) * h));
                var isWhiteBubble = !isFloating && ((b.bg || '#FFFFFF').toUpperCase() === '#FFFFFF');
                var bgCol = isFloating ? 'rgba(12,12,16,0.84)' : (isWhiteBubble ? 'rgba(255,255,255,0.97)' : (b.bg || '#FFFFFF'));
                var fgCol = isFloating ? '#FFFFFF' : (isWhiteBubble ? '#111111' : (b.fg || '#111111'));

                // Widen narrow manga boxes cleanly so Russian words stay intact
                var boxW = maskW;
                var boxH = maskH;
                var boxX = maskX;
                var boxY = maskY;
                var centerX = maskX + maskW / 2;
                var centerY = maskY + maskH / 2;
                if (!isFloating && b.t.length >= 4 && boxW < w * 0.34) {
                  var targetMinW = Math.min(w * 0.46, Math.max(boxW * 1.45, Math.sqrt(b.t.length) * 16.0));
                  boxW = Math.max(boxW, targetMinW);
                  boxX = Math.max(2, Math.min(w - boxW - 2, centerX - boxW / 2));
                }
                var radius = isFloating ? '7px' : '8px';
                var padV = isFloating ? 2 : 3;
                var padH = isFloating ? 5 : 4;

                var maskEl = document.createElement('div');
                var maskShadow = isFloating
                  ? 'backdrop-filter:blur(4px);-webkit-backdrop-filter:blur(4px);box-shadow:0 2px 6px rgba(0,0,0,0.28);'
                  : ('box-shadow:0 0 3px 2px ' + bgCol + ';');
                maskEl.style.cssText = 'position:absolute;left:' + boxX.toFixed(1) + 'px;top:' + boxY.toFixed(1) + 'px;width:' + boxW.toFixed(1) + 'px;height:' + boxH.toFixed(1) + 'px;background:' + bgCol + ';border-radius:' + radius + ';' + maskShadow;
                bgLayer.appendChild(maskEl);

                var box = document.createElement('div');
                box.setAttribute('lang', targetLang);
                var estLineH = (b.lh && b.lh > 0.005) ? (b.lh * h * 0.88) : 12.2;
                var areaFont = Math.sqrt((boxW * boxH) / Math.max(5, b.t.length * 1.05)) * 0.94;
                var startFont = Math.max(fontFloor, Math.min(isFloating ? 13.5 : 12.8, Math.min(areaFont, estLineH * 1.08)));
                var textShadow = isFloating ? 'text-shadow:0 1px 2px rgba(0,0,0,0.65);' : '';
                box.style.cssText = 'position:absolute;left:' + boxX.toFixed(1) + 'px;top:' + boxY.toFixed(1) + 'px;width:' + boxW.toFixed(1) + 'px;min-height:' + boxH.toFixed(1) + 'px;display:flex;align-items:center;justify-content:center;text-align:center;color:' + fgCol + ';padding:' + padV + 'px ' + padH + 'px;box-sizing:border-box;overflow:visible;' + textShadow;

                var span = document.createElement('span');
                span.textContent = b.t;
                span.style.cssText = 'display:block;width:100%;font:600 ' + startFont.toFixed(1) + 'px/1.08 -apple-system,BlinkMacSystemFont,sans-serif;text-align:center;word-break:keep-all;overflow-wrap:normal;hyphens:none;-webkit-hyphens:none;letter-spacing:-0.02em;';
                box.appendChild(span);
                textLayer.appendChild(box);

                // First shrink gently down to 8.0px before widening bubble further
                var curF = startFont;
                var guard = 0;
                var softFloor = Math.min(startFont, 8.0);
                var maxInnerW = Math.max(14, boxW - padH * 2);
                var maxInnerH = Math.max(12, boxH - padV * 2);
                while (guard < 30 && curF > softFloor) {
                  var sr0 = span.getBoundingClientRect();
                  if (Math.max(span.scrollWidth || 0, sr0.width) <= maxInnerW + 0.5 && Math.max(span.scrollHeight || 0, sr0.height) <= maxInnerH + 0.5) break;
                  curF = Math.max(softFloor, curF - 0.4);
                  span.style.fontSize = curF.toFixed(1) + 'px';
                  guard++;
                }

                // Expand width for intact words before shrinking all the way to fontFloor
                var midRect = span.getBoundingClientRect();
                var midW = Math.max(span.scrollWidth || 0, midRect.width);
                if (midW + padH * 2 > boxW && boxW < w - 6) {
                  boxW = Math.min(w - 4, midW + padH * 2 + 6);
                  boxX = Math.max(2, Math.min(w - boxW - 2, centerX - boxW / 2));
                  box.style.width = boxW.toFixed(1) + 'px';
                  box.style.left = boxX.toFixed(1) + 'px';
                  maxInnerW = Math.max(14, boxW - padH * 2);
                }

                while (guard < 55 && curF > fontFloor) {
                  var sr = span.getBoundingClientRect();
                  if (Math.max(span.scrollWidth || 0, sr.width) <= maxInnerW + 0.5 && Math.max(span.scrollHeight || 0, sr.height) <= maxInnerH + 0.5) break;
                  curF = Math.max(fontFloor, curF - 0.4);
                  span.style.fontSize = curF.toFixed(1) + 'px';
                  guard++;
                }

                // Only break a giant single word if the bubble already spans near full width
                var finalRect = span.getBoundingClientRect();
                var finalW = Math.max(span.scrollWidth || 0, finalRect.width);
                if (finalW + padH * 2 > boxW) {
                  if (boxW < w - 6) {
                    boxW = Math.min(w - 4, finalW + padH * 2 + 6);
                    boxX = Math.max(2, Math.min(w - boxW - 2, centerX - boxW / 2));
                    box.style.width = boxW.toFixed(1) + 'px';
                    box.style.left = boxX.toFixed(1) + 'px';
                  }
                  if (finalW + padH * 2 > boxW) {
                    span.style.overflowWrap = 'break-word';
                    span.style.wordBreak = 'break-word';
                  }
                }
                finalRect = span.getBoundingClientRect();
                var finalH = Math.max(span.scrollHeight || 0, finalRect.height);
                if (finalH + padV * 2 > boxH) {
                  boxH = Math.min(h - 4, finalH + padV * 2 + 4);
                  boxY = Math.max(2, Math.min(h - boxH - 2, centerY - boxH / 2));
                }
                box.style.top = boxY.toFixed(1) + 'px';
                box.style.height = boxH.toFixed(1) + 'px';

                // Keep background mask synced 1:1 with final text box
                maskEl.style.left = boxX.toFixed(1) + 'px';
                maskEl.style.top = boxY.toFixed(1) + 'px';
                maskEl.style.width = boxW.toFixed(1) + 'px';
                maskEl.style.height = boxH.toFixed(1) + 'px';
              }
              if (window.__doOverlayByImg) window.__doOverlayByImg.set(img, layer);
              applied = true;
            }
            if (!applied && window.__doTranslatedImgs) {
              window.__doTranslatedImgs.delete(imgUrl);
            }
          };

          window.__doRestoreOriginal = function(userToggled) {
            window.__doTranslateActive = false;
            window.__doTranslateLang = '';
            var saved = window.__doOrigTextNodes || [];
            for (var i = 0; i < saved.length; i++) {
              try {
                saved[i].node.nodeValue = saved[i].orig;
                if (saved[i].owner && saved[i].owner.removeAttribute) saved[i].owner.removeAttribute('data-orig-text');
              } catch(e) {}
            }
            window.__doOrigTextNodes = [];
            window.__doBatchMap = {};
            window.__doPendingBatches = 0;
            removeAllOverlays();
            if (window.__doImgObserver) { window.__doImgObserver.disconnect(); window.__doImgObserver = null; }
            if (window.__doMutObserver) { window.__doMutObserver.disconnect(); window.__doMutObserver = null; }
            if (window.__doScrollHandler) { window.removeEventListener('scroll', window.__doScrollHandler); window.__doScrollHandler = null; }
            if (window.__doResizeHandler) { window.removeEventListener('resize', window.__doResizeHandler); window.__doResizeHandler = null; }
            if (window.__doPopstateHandler) { window.removeEventListener('popstate', window.__doPopstateHandler); window.__doPopstateHandler = null; }
            notify({ pageTranslateState: false, userToggled: !!userToggled });
          };

          var skipTags = {
            SCRIPT:1, STYLE:1, NOSCRIPT:1, CODE:1, PRE:1, TEXTAREA:1, INPUT:1, SELECT:1, SVG:1,
            MATH:1, OPTION:1, KBD:1, SAMP:1, VAR:1, TITLE:1
          };
          var blockTags = {
            P:1, H1:1, H2:1, H3:1, H4:1, H5:1, H6:1, LI:1, TD:1, TH:1, BLOCKQUOTE:1,
            FIGCAPTION:1, LABEL:1, BUTTON:1, A:1, SUMMARY:1, DT:1, DD:1, CAPTION:1
          };

          function isIconFontElement(el) {
            try {
              var cls = (typeof el.className === 'string' ? el.className : '').toLowerCase();
              if (/\b(fa|fas|far|fab|fal|material-icons|material-symbols|icon|iconfont|glyphicon|lucide|bi-|ri-)\b/.test(cls)) return true;
              var st = window.getComputedStyle(el);
              if (st && st.fontFamily && /font\s?awesome|material\s?(icons|symbols)|icomoon|glyphicons|ionicons/i.test(st.fontFamily)) return true;
            } catch(e) {}
            return false;
          }

          function shouldSkipParent(parent) {
            if (!parent || skipTags[parent.tagName]) return true;
            if (parent.isContentEditable) return true;
            if (parent.closest && parent.closest('.__do-ocr-layer, .notranslate, [translate="no"], [contenteditable="true"], code, pre, kbd, samp, svg, math, script, style, noscript, input, textarea, select')) return true;
            if (isIconFontElement(parent)) return true;
            try {
              var st = window.getComputedStyle(parent);
              if (st && (st.display === 'none' || st.visibility === 'hidden')) return true;
            } catch(e) {}
            return false;
          }

          function shouldSkipText(val) {
            if (val.length < 2 || val.length > 2200) return true;
            if (/^[\s\d.,:;!?()\[\]{}+\-*/=%$€£₽¥@#&|~^<>]+$/.test(val)) return true;
            if (/^(https?:\/\/|www\.|mailto:|@[\w.-]+)/i.test(val)) return true;
            if (/^[\w.+-]+@[\w-]+\.[\w.-]+$/.test(val)) return true;
            if (/^v?\d+(\.\d+){1,4}(-[\w.-]+)?$/i.test(val)) return true;
            var letMatch = val.match(/[A-Za-z\u00C0-\u024F\u0400-\u04FF\u0600-\u06FF\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF]/g);
            if (!letMatch || letMatch.length < 2) return true;
            if (targetLang === 'ru' || targetLang === 'uk') {
              var cyr = val.match(/[\u0400-\u04FF]/g);
              if (cyr && (cyr.length / letMatch.length) > 0.72) return true;
            }
            return false;
          }

          function hasNestedBlock(el) {
            var kids = el.querySelectorAll('p,h1,h2,h3,h4,h5,h6,li,td,th,blockquote,figcaption,div,section,article,ul,ol,table,form');
            for (var i = 0; i < kids.length; i++) {
              if (!skipTags[kids[i].tagName]) return true;
            }
            return false;
          }

          function hasOnlySafeInlineChildren(el) {
            var allowed = { A:1, B:1, STRONG:1, I:1, EM:1, U:1, S:1, SPAN:1, SMALL:1, SUB:1, SUP:1, MARK:1, BR:1, TIME:1, ABBR:1, Q:1, CITE:1 };
            var all = el.querySelectorAll('*');
            for (var i = 0; i < all.length; i++) {
              var k = all[i];
              if (skipTags[k.tagName] || isIconFontElement(k)) return false;
              if (!allowed[k.tagName]) return false;
              if (k.querySelector('img, svg, video, input, button')) return false;
            }
            return true;
          }

          function dispatchBatches(ordered, firstSize, nextSize) {
            if (!ordered.length) return;
            var docLang = (document.documentElement && document.documentElement.lang) ? String(document.documentElement.lang).trim() : '';
            var pos = 0;
            var step = firstSize;
            while (pos < ordered.length) {
              var slice = ordered.slice(pos, pos + step);
              pos += step;
              step = nextSize;
              var bNodes = [], bTexts = [];
              for (var t = 0; t < slice.length; t++) {
                bNodes.push(slice[t].node);
                bTexts.push(slice[t].text);
              }
              var bid = ++window.__doTextBatchSeq;
              window.__doBatchMap[bid] = bNodes;
              window.__doPendingBatches++;
              notify({ translatePageBatch: { id: bid, texts: bTexts, target: targetLang, sourceLang: docLang } });
            }
          }

          function scanRoots(roots, useViewportPriority) {
            if (!window.__doTranslateActive || !roots || !roots.length) return;
            var vh = window.innerHeight || 844;
            var visibleItems = [], offscreenItems = [];
            var claimedTextNodes = new WeakSet();

            function enqueueEntry(entry, el) {
              if (useViewportPriority && el && el.getBoundingClientRect) {
                var rect = el.getBoundingClientRect();
                if (rect.bottom >= -150 && rect.top <= vh + 350) visibleItems.push(entry);
                else offscreenItems.push(entry);
              } else {
                visibleItems.push(entry);
              }
            }

            // Pass 1: translate coherent block-level sentences together (preserves word order & inline spacing)
            for (var bIdx = 0; bIdx < roots.length; bIdx++) {
              var broot = roots[bIdx];
              if (!broot || (broot.nodeType !== 1 && broot.nodeType !== 9)) continue;
              if (window.__doOrigTextNodes.length >= 2600) break;
              var candidates = [];
              if (broot.nodeType === 1 && blockTags[broot.tagName]) candidates.push(broot);
              if (broot.querySelectorAll) {
                var found = broot.querySelectorAll('p,h1,h2,h3,h4,h5,h6,li,td,th,blockquote,figcaption,label,button,a,summary,dt,dd,caption');
                for (var fi = 0; fi < found.length; fi++) candidates.push(found[fi]);
              }
              for (var ci = 0; ci < candidates.length; ci++) {
                var el = candidates[ci];
                if (window.__doSeenNodes.has(el) || shouldSkipParent(el)) continue;
                if (hasNestedBlock(el) || !hasOnlySafeInlineChildren(el)) continue;
                var innerText = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
                if (shouldSkipText(innerText)) continue;
                var tw = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null);
                var subNodes = [];
                var tn;
                var alreadyClaimed = false;
                while ((tn = tw.nextNode())) {
                  if (claimedTextNodes.has(tn) || window.__doSeenNodes.has(tn)) { alreadyClaimed = true; break; }
                  subNodes.push(tn);
                }
                if (alreadyClaimed || !subNodes.length) continue;
                if (subNodes.length === 1) {
                  var sn = subNodes[0];
                  var sraw = sn.nodeValue || '';
                  if (shouldSkipText(sraw.trim())) continue;
                  window.__doSeenNodes.add(el);
                  window.__doSeenNodes.add(sn);
                  claimedTextNodes.add(sn);
                  try { el.setAttribute('data-orig-text', sraw); } catch(e) {}
                  window.__doOrigTextNodes.push({ node: sn, orig: sraw, owner: el });
                  enqueueEntry({ node: sn, text: sraw }, el);
                } else if (!el.querySelector('a, button')) {
                  var firstNode = subNodes[0];
                  var origRecords = [];
                  for (var si = 0; si < subNodes.length; si++) {
                    var nodeRef = subNodes[si];
                    claimedTextNodes.add(nodeRef);
                    window.__doSeenNodes.add(nodeRef);
                    origRecords.push({ node: nodeRef, orig: nodeRef.nodeValue || '' });
                    window.__doOrigTextNodes.push({ node: nodeRef, orig: nodeRef.nodeValue || '', owner: si === 0 ? el : null });
                  }
                  window.__doSeenNodes.add(el);
                  try { el.setAttribute('data-orig-text', innerText); } catch(e) {}
                  var blockNode = { __isBlockRef: true, first: firstNode, rest: origRecords.slice(1) };
                  enqueueEntry({ node: blockNode, text: innerText }, el);
                }
                if (window.__doOrigTextNodes.length >= 2600) break;
              }
            }

            // Pass 2: fallback for standalone text nodes outside block tags
            for (var rIdx = 0; rIdx < roots.length; rIdx++) {
              if (window.__doOrigTextNodes.length >= 2600) break;
              var root = roots[rIdx];
              if (!root || (root.nodeType !== 1 && root.nodeType !== 3 && root.nodeType !== 9)) continue;
              if (root.nodeType === 3) {
                var tp = root.parentElement;
                if (window.__doSeenNodes.has(root) || claimedTextNodes.has(root) || shouldSkipParent(tp)) continue;
                var tv = (root.nodeValue || '').trim();
                if (shouldSkipText(tv)) continue;
                window.__doSeenNodes.add(root);
                window.__doOrigTextNodes.push({ node: root, orig: root.nodeValue });
                visibleItems.push({ node: root, text: root.nodeValue });
                continue;
              }
              var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
              var n;
              while ((n = walker.nextNode())) {
                if (window.__doSeenNodes.has(n) || claimedTextNodes.has(n)) continue;
                var parent = n.parentElement;
                if (shouldSkipParent(parent)) continue;
                var raw = n.nodeValue || '';
                var val = raw.trim();
                if (shouldSkipText(val)) continue;
                window.__doSeenNodes.add(n);
                window.__doOrigTextNodes.push({ node: n, orig: raw });
                enqueueEntry({ node: n, text: raw }, parent);
                if (window.__doOrigTextNodes.length >= 2600) break;
              }
            }
            var ordered = visibleItems.concat(offscreenItems);
            dispatchBatches(ordered, useViewportPriority ? 18 : 48, 48);
          }

          function tryCanvasDataURL(img) {
            try {
              if (!img.complete || img.naturalWidth < 120 || img.naturalHeight < 85) return null;
              var scale = Math.min(1, maxCanvasW / img.naturalWidth);
              var cw = Math.max(1, Math.round(img.naturalWidth * scale));
              var ch = Math.max(1, Math.round(img.naturalHeight * scale));
              var c = document.createElement('canvas');
              c.width = cw; c.height = ch;
              var ctx = c.getContext('2d');
              if (!ctx) return null;
              ctx.imageSmoothingEnabled = true;
              ctx.imageSmoothingQuality = isAccurate ? 'high' : 'medium';
              ctx.drawImage(img, 0, 0, cw, ch);
              var dataUrl = c.toDataURL('image/jpeg', jpegQuality);
              if (dataUrl && dataUrl.length < maxDataLen) return dataUrl;
            } catch(e) {}
            return null;
          }

          function queueImage(img) {
            try {
              if (!window.__doTranslateActive || !img) return;
              if (!isImgOnScreen(img)) {
                clearOverlayForImg(img);
                return;
              }
              var u = img.currentSrc || img.src || '';
              if (!u || !/^https?:\/\//i.test(u)) return;
              if (window.__doOverlayByImg && window.__doOverlayByImg.has(img)) {
                var existingLayer = window.__doOverlayByImg.get(img);
                if (existingLayer && existingLayer.getAttribute('data-src') === u) return;
                clearOverlayForImg(img);
              }
              if (window.__doTranslatedImgs.has(u)) return;
              if (!img.complete || img.naturalWidth < 10) {
                if (!window.__doWaitingImgs.has(img)) {
                  window.__doWaitingImgs.add(img);
                  img.addEventListener('load', function() { queueImage(img); }, { once: true });
                }
                return;
              }
              window.__doTranslatedImgs.add(u);
              var b64 = tryCanvasDataURL(img);
              notify({ translateImageURL: { url: u, target: targetLang, dataURL: b64 || '' } });
            } catch(e) {}
          }

          function scanVisibleImages() {
            if (!window.__doTranslateActive) return;
            pruneStaleOverlays();
            var imgs = document.querySelectorAll('img');
            for (var i = 0; i < imgs.length; i++) {
              var img = imgs[i];
              if (isImgOnScreen(img)) {
                queueImage(img);
              } else {
                clearOverlayForImg(img);
              }
              if (window.__doImgObserver && window.__doObservedImgs && !window.__doObservedImgs.has(img)) {
                window.__doObservedImgs.add(img);
                window.__doImgObserver.observe(img);
              }
            }
          }

          if (window.IntersectionObserver) {
            window.__doImgObserver = new IntersectionObserver(function(entries) {
              for (var k = 0; k < entries.length; k++) {
                if (entries[k].isIntersecting) queueImage(entries[k].target);
                else clearOverlayForImg(entries[k].target);
              }
            }, { rootMargin: '120px 0px' });
          }

          var scrollTimer = null;
          window.__doScrollHandler = function() {
            if (scrollTimer) return;
            scrollTimer = setTimeout(function() {
              scrollTimer = null;
              scanVisibleImages();
            }, 80);
          };
          window.addEventListener('scroll', window.__doScrollHandler, { passive: true });

          window.__doResizeHandler = function() {
            pruneStaleOverlays();
          };
          window.addEventListener('resize', window.__doResizeHandler, { passive: true });

          function rescanForSPARoute() {
            if (!window.__doTranslateActive) return;
            if (location.href !== window.__doLastHref) {
              window.__doLastHref = location.href;
              removeAllOverlays();
            }
            setTimeout(function() {
              if (!window.__doTranslateActive) return;
              pruneStaleOverlays();
              scanRoots([document.body || document.documentElement], true);
              scanVisibleImages();
            }, 220);
          }
          window.__doPopstateHandler = rescanForSPARoute;
          window.__doOnRouteChange = rescanForSPARoute;
          window.addEventListener('popstate', rescanForSPARoute);

          if (window.MutationObserver) {
            var pendingRoots = [];
            var mutTimer = null;
            function flushPendingRoots() {
              mutTimer = null;
              if (!window.__doTranslateActive) { pendingRoots.length = 0; return; }
              var batch = pendingRoots.splice(0, 60);
              scanRoots(batch, false);
              scanVisibleImages();
              if (pendingRoots.length > 0 && !mutTimer) {
                mutTimer = setTimeout(flushPendingRoots, 220);
              }
            }
            window.__doMutObserver = new MutationObserver(function(mutations) {
              if (location.href !== window.__doLastHref) {
                window.__doLastHref = location.href;
                removeAllOverlays();
              }
              var needPrune = false;
              for (var i = 0; i < mutations.length; i++) {
                var m = mutations[i];
                if (m.type === 'childList') {
                  if (m.removedNodes && m.removedNodes.length) needPrune = true;
                  if (m.addedNodes) {
                    for (var j = 0; j < m.addedNodes.length; j++) {
                      var node = m.addedNodes[j];
                      if (node.classList && node.classList.contains('__do-ocr-layer')) continue;
                      pendingRoots.push(node);
                    }
                  }
                } else if (m.type === 'attributes' && m.target && m.target.tagName === 'IMG') {
                  clearOverlayForImg(m.target);
                  needPrune = true;
                  queueImage(m.target);
                }
              }
              if (needPrune) pruneStaleOverlays();
              if (mutTimer || !pendingRoots.length) return;
              mutTimer = setTimeout(flushPendingRoots, 220);
            });
            window.__doMutObserver.observe(document.body || document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src', 'srcset'] });
          }

          scanRoots([document.body || document.documentElement], true);
          scanVisibleImages();
          notify({ pageTranslateState: true, userToggled: true });
          return 'started';
        })();
        """#
    }


    // Highest-resolution image resolver for long-press -> «Сохранить в галерею» (original quality)
    static let imageContextScriptSource: String = #"""
    (function() {
      if (window.__darkOnionImgCtx) return;
      window.__darkOnionImgCtx = true;
      function bestFromSrcset(srcset) {
        if (!srcset) return null;
        var bestUrl = null, bestScore = -1;
        var parts = srcset.split(',');
        for (var i = 0; i < parts.length; i++) {
          var seg = parts[i].trim().split(/\s+/);
          if (!seg[0]) continue;
          var score = 1;
          if (seg[1]) {
            var v = parseFloat(seg[1]);
            if (seg[1].endsWith('w')) score = v || 1;
            else if (seg[1].endsWith('x')) score = (v || 1) * 1000;
          }
          if (score >= bestScore) { bestScore = score; bestUrl = seg[0]; }
        }
        return bestUrl;
      }
      function isImgHref(u) {
        return /\.(jpe?g|png|webp|gif|avif|heic|bmp|tiff?)(\?|$|#)/i.test(u || '');
      }
      function isVideoOrControl(el, x, y) {
        if (el) {
          if (el.tagName === 'VIDEO') return true;
          if (el.closest && (el.closest('video') || el.closest('.__do-dl-btn'))) return true;
        }
        if (typeof x === 'number' && typeof y === 'number' && document.querySelectorAll) {
          var vs = document.querySelectorAll('video');
          for (var i = 0; i < vs.length; i++) {
            var r = vs[i].getBoundingClientRect();
            if (r.width >= 60 && r.height >= 40 && x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) {
              return true;
            }
          }
        }
        return false;
      }
      function resolveBestImage(el, includeComputedBg) {
        if (!el) return null;
        if (isVideoOrControl(el, null, null)) return null;
        var img = (el.tagName === 'IMG') ? el : (el.closest ? el.closest('img') : null);
        if (!img && el.querySelector && includeComputedBg) img = el.querySelector('img');
        if (img) {
          var link = img.closest ? img.closest('a[href]') : null;
          if (link && isImgHref(link.href)) {
            return { url: link.href, alt: img.alt || '' };
          }
          var pic = img.closest ? img.closest('picture') : null;
          if (pic) {
            var sources = pic.querySelectorAll('source[srcset]');
            for (var s = 0; s < sources.length; s++) {
              var cand = bestFromSrcset(sources[s].getAttribute('srcset'));
              if (cand) try { return { url: new URL(cand, location.href).href, alt: img.alt || '' }; } catch(e) {}
            }
          }
          var attrs = ['data-original', 'data-full', 'data-hires', 'data-zoom-image', 'data-large', 'data-src', 'data-lazy-src'];
          for (var a = 0; a < attrs.length; a++) {
            var val = img.getAttribute(attrs[a]);
            if (val && !val.startsWith('data:')) {
              try {
                var absAttr = new URL(val, location.href).href;
                if (/^https?:\/\//i.test(absAttr)) return { url: absAttr, alt: img.alt || '' };
              } catch(e) {}
            }
          }
          var fromSet = bestFromSrcset(img.getAttribute('srcset'));
          if (fromSet) {
            try { return { url: new URL(fromSet, location.href).href, alt: img.alt || '' }; } catch(e) {}
          }
          var raw = img.currentSrc || img.src || '';
          if (raw && !raw.startsWith('data:')) {
            try { return { url: new URL(raw, location.href).href, alt: img.alt || '' }; } catch(e) {}
          }
        }
        if (includeComputedBg) {
          try {
            var cur = el;
            for (var d = 0; d < 3 && cur; d++) {
              var bg = window.getComputedStyle(cur).backgroundImage || '';
              var m = bg.match(/url\(["']?(https?:\/\/[^"')]+)["']?\)/i);
              if (m && m[1]) return { url: m[1], alt: '' };
              cur = cur.parentElement;
            }
          } catch(e) {}
        }
        return null;
      }
      window.__darkOnionImageAt = function(x, y) {
        var el = document.elementFromPoint(x, y);
        if (isVideoOrControl(el, x, y)) return null;
        var res = resolveBestImage(el, true);
        return res ? res.url : null;
      };
      // Zero getComputedStyle on touchstart to prevent layout thrashing during scrolling!
      function track(e) {
        var t = e.target;
        var touch = (e.touches && e.touches[0]) ? e.touches[0] : null;
        if (isVideoOrControl(t, touch ? touch.clientX : e.clientX, touch ? touch.clientY : e.clientY)) {
          window.__darkOnionLastTouchedImage = null;
          try { window.webkit.messageHandlers.darkOnionClient.postMessage({ touchedImage: '' }); } catch(err) {}
          return;
        }
        var res = resolveBestImage(t, e.type === 'contextmenu');
        window.__darkOnionLastTouchedImage = res ? res.url : null;
        if (res && res.url) {
          try { window.webkit.messageHandlers.darkOnionClient.postMessage({ touchedImage: res.url }); } catch(err) {}
        }
      }
      document.addEventListener('touchstart', track, { capture: true, passive: true });
      document.addEventListener('contextmenu', track, { capture: true, passive: true });
    })();
    """#

    // Main-frame only login form detection & safe React/Vue-compatible autofill
    static let passwordFormScriptSource: String = """
    (function() {
      if (window.__darkOnionPwdHook) return;
      window.__darkOnionPwdHook = true;
      var lastFocusedField = null;
      var lastUserValue = '';
      var blurTimer = null;
      var loginHintRx = /user|login|email|e-mail|mail|phone|tel|account|nick|signin|sign-in|identifier|логин|почт|телефон/i;
      function send(payload) {
        try { window.webkit.messageHandlers.darkOnionClient.postMessage(payload); } catch(e) {}
      }
      function isSecureOrigin() {
        var proto = (location.protocol || '').toLowerCase();
        var host = (location.hostname || '').toLowerCase();
        return proto === 'https:' || host.endsWith('.onion');
      }
      function isVisibleInput(el) {
        if (!el || el.disabled || el.readOnly) return false;
        var t = (el.type || 'text').toLowerCase();
        if (t === 'hidden' || t === 'checkbox' || t === 'radio' || t === 'submit' || t === 'button' || t === 'reset' || t === 'file') return false;
        try {
          var st = window.getComputedStyle(el);
          if (st && (st.display === 'none' || st.visibility === 'hidden' || parseFloat(st.opacity) === 0)) return false;
          var r = el.getBoundingClientRect();
          if (r.width < 12 || r.height < 12) return false;
        } catch(e) {}
        return true;
      }
      function isPasswordField(el) {
        if (!el || el.tagName !== 'INPUT') return false;
        var t = (el.type || '').toLowerCase();
        var ac = (el.getAttribute('autocomplete') || '').toLowerCase();
        return t === 'password' || ac.indexOf('current-password') >= 0 || ac.indexOf('new-password') >= 0;
      }
      function fieldHintText(el) {
        return [
          el.name || '', el.id || '', el.placeholder || '',
          el.getAttribute('aria-label') || '', el.getAttribute('autocomplete') || ''
        ].join(' ').toLowerCase();
      }
      function isLoginField(el) {
        if (!el || el.tagName !== 'INPUT' || isPasswordField(el)) return false;
        var t = (el.type || 'text').toLowerCase();
        if (t === 'search' || t === 'number' || t === 'date' || t === 'hidden') return false;
        var ac = (el.getAttribute('autocomplete') || '').toLowerCase();
        if (/\\b(username|email|tel)\\b/.test(ac)) return true;
        if (t === 'email' || t === 'tel') return true;
        if (t === 'text') {
          if (loginHintRx.test(fieldHintText(el))) return true;
          var container = el.form || (el.closest && el.closest('[role="dialog"], main, section, .login, .auth, .signin'));
          if (container && container.querySelector) {
            var pw = container.querySelector('input[type="password"], input[autocomplete*="password"]');
            if (pw && el.compareDocumentPosition && (el.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING)) {
              return true;
            }
          }
        }
        return false;
      }
      function isAuthField(el) {
        return isVisibleInput(el) && (isPasswordField(el) || isLoginField(el));
      }
      function eventTarget(e) {
        if (e.composedPath) {
          var path = e.composedPath();
          if (path && path.length) return path[0];
        }
        return e.target;
      }
      function findAllInputs(root) {
        var out = [];
        try {
          var list = (root || document).querySelectorAll('input');
          for (var i = 0; i < list.length; i++) out.push(list[i]);
        } catch(e) {}
        return out;
      }
      function findUserField(root, pwInput) {
        var inputs = findAllInputs(root || document);
        var candidate = null;
        for (var i = 0; i < inputs.length; i++) {
          var el = inputs[i];
          if (pwInput && el === pwInput) break;
          if (!isVisibleInput(el) && !el.value) continue;
          if (isLoginField(el)) candidate = el;
          else if (!candidate && pwInput) {
            var t = (el.type || 'text').toLowerCase();
            if (t === 'text' || t === 'email' || t === 'tel') candidate = el;
          }
        }
        if (!candidate && !pwInput) {
          if (lastFocusedField && isLoginField(lastFocusedField) && isVisibleInput(lastFocusedField)) return lastFocusedField;
          for (var j = 0; j < inputs.length; j++) {
            if (isVisibleInput(inputs[j]) && isLoginField(inputs[j])) return inputs[j];
          }
        }
        return candidate;
      }
      function setNativeValue(el, value) {
        if (!el) return false;
        try {
          var prev = el.value;
          var proto = window.HTMLInputElement && window.HTMLInputElement.prototype;
          var desc = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
          if (desc && desc.set) desc.set.call(el, value);
          else el.value = value;
          if (el._valueTracker && el._valueTracker.setValue) {
            el._valueTracker.setValue(prev);
          }
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('blur', { bubbles: true, composed: true }));
          return true;
        } catch(e) {
          return false;
        }
      }
      function notifyFocus(el, kind) {
        if (blurTimer) { clearTimeout(blurTimer); blurTimer = null; }
        lastFocusedField = el;
        send({ passwordFieldFocused: true, authFieldKind: kind });
      }
      function handlePossibleFocus(e) {
        var t = eventTarget(e);
        if (!isAuthField(t)) return;
        if (!isSecureOrigin()) return;
        notifyFocus(t, isPasswordField(t) ? 'password' : 'username');
      }
      document.addEventListener('focusin', handlePossibleFocus, true);
      document.addEventListener('click', handlePossibleFocus, true);
      document.addEventListener('input', function(e) {
        var t = eventTarget(e);
        if (t && isLoginField(t) && t.value) lastUserValue = String(t.value).trim();
      }, true);
      document.addEventListener('focusout', function(e) {
        var t = eventTarget(e);
        if (!t || t.tagName !== 'INPUT') return;
        if (!isPasswordField(t) && !isLoginField(t)) return;
        if (blurTimer) clearTimeout(blurTimer);
        blurTimer = setTimeout(function() {
          var a = document.activeElement;
          if (!a || !isAuthField(a)) {
            send({ passwordFieldFocused: false });
          }
        }, 280);
      }, true);
      try {
        var mo = new MutationObserver(function() {
          var a = document.activeElement;
          if (isAuthField(a) && isSecureOrigin()) {
            notifyFocus(a, isPasswordField(a) ? 'password' : 'username');
          }
        });
        mo.observe(document.documentElement || document, { childList: true, subtree: true });
      } catch(e) {}
      document.addEventListener('submit', function(e) {
        try {
          if (!isSecureOrigin()) return;
          var form = e.target;
          if (!form || !form.querySelector) return;
          var actionAttr = (form.getAttribute && form.getAttribute('action')) || '';
          if (/^http:\\/\\//i.test(actionAttr) && !(location.hostname || '').toLowerCase().endsWith('.onion')) return;
          var pws = form.querySelectorAll('input[type="password"], input[autocomplete*="password"]');
          var pw = null;
          for (var i = 0; i < pws.length; i++) {
            if (pws[i].value && pws[i].value.length >= 1) { pw = pws[i]; break; }
          }
          if (!pw) return;
          var uf = findUserField(form, pw);
          var uname = uf && uf.value ? uf.value.trim() : lastUserValue;
          send({
            passwordSubmitted: {
              host: location.hostname || '',
              username: uname || '',
              password: pw.value
            }
          });
        } catch(err) {}
      }, true);
      window.__darkOnionFillLogin = function(user, pass) {
        if (!isSecureOrigin()) return false;
        var allInputs = findAllInputs(document);
        var pw = null;
        if (lastFocusedField && isPasswordField(lastFocusedField) && document.contains(lastFocusedField)) {
          pw = lastFocusedField;
        } else if (document.activeElement && isPasswordField(document.activeElement)) {
          pw = document.activeElement;
        } else {
          for (var i = 0; i < allInputs.length; i++) {
            if (isPasswordField(allInputs[i]) && isVisibleInput(allInputs[i])) { pw = allInputs[i]; break; }
          }
        }
        var root = (pw && pw.form) ? pw.form : ((lastFocusedField && lastFocusedField.form) ? lastFocusedField.form : document);
        var uf = findUserField(root, pw);
        var filledUser = false, filledPass = false;
        if (uf && user) filledUser = setNativeValue(uf, user);
        if (pw && pass) filledPass = setNativeValue(pw, pass);
        return filledUser || filledPass;
      };
      window.__darkOnionFillPassword = function(pass) {
        if (!isSecureOrigin()) return false;
        var allInputs = findAllInputs(document);
        var pw = (document.activeElement && isPasswordField(document.activeElement))
          ? document.activeElement
          : ((lastFocusedField && isPasswordField(lastFocusedField) && document.contains(lastFocusedField)) ? lastFocusedField : null);
        if (!pw) {
          for (var i = 0; i < allInputs.length; i++) {
            if (isPasswordField(allInputs[i]) && isVisibleInput(allInputs[i])) { pw = allInputs[i]; break; }
          }
        }
        if (!pw) return false;
        var ok = setNativeValue(pw, pass || '');
        if (pw.form) {
          var allPw = pw.form.querySelectorAll('input[type="password"], input[autocomplete="new-password"]');
          for (var j = 0; j < allPw.length; j++) {
            var ac = (allPw[j].getAttribute('autocomplete') || '').toLowerCase();
            if (allPw[j] !== pw && isVisibleInput(allPw[j]) && !allPw[j].value && ac !== 'current-password') {
              setNativeValue(allPw[j], pass || '');
            }
          }
        }
        return ok;
      };
    })();
    """

    static let trackerCounterScriptSource: String = """
    (function() {
      if (window.__darkOnionTrackerHook) return;
      window.__darkOnionTrackerHook = true;
      var origFetch = window.fetch;
      if (!origFetch) return;
      var domains = ['doubleclick.net','google-analytics.com','googletagmanager.com','mc.yandex.ru','facebook.net','popads.net','exoclick.com','juicyads.com','trafficjunky.net','taboola.com','outbrain.com','adsterra.com','propellerads.com'];
      window.fetch = function(input) {
        var raw = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
        try {
          var h = raw ? new URL(raw, location.href).host.toLowerCase() : '';
          for (var i = 0; i < domains.length; i++) {
            var d = domains[i];
            if (h === d || (h.length > d.length && h.slice(-(d.length + 1)) === '.' + d)) {
              try { window.webkit.messageHandlers.darkOnionStats.postMessage({ blocked: 1 }); } catch(e) {}
              return Promise.reject(new Error('Blocked by Aura Block'));
            }
          }
        } catch(e) {}
        return origFetch.apply(this, arguments);
      };
    })();
    """

    static let readerModeExtractScript: String = """
    (function() {
      var titleEl = document.querySelector('#firstHeading, article h1, main h1, h1');
      var title = ((titleEl && titleEl.textContent) || document.title || '').replace(/\\s+/g, ' ').trim();
      var root = document.querySelector('#mw-content-text .mw-parser-output')
              || document.querySelector('article')
              || document.querySelector('[role="main"]')
              || document.querySelector('main')
              || document.body;
      var paras = [];
      var seen = {};
      if (root) {
        var clone = root.cloneNode(true);
        var junkSel = [
          'style', 'script', 'noscript', 'template', 'svg', 'canvas', 'iframe', 'object', 'embed', 'form', 'button', 'input', 'select', 'textarea',
          'nav', 'header', 'footer', 'aside', '[role="navigation"]', '[aria-hidden="true"]',
          '.mw-editsection', '.mw-jump-link', '.mw-indicators', '.mw-empty-elt', '.mw-cite-backlink',
          '.navbox', '.vertical-navbox', '.sidebar', '.sistersitebox', '.metadata', '.mbox-small', '.ambox', '.tmbox', '.ombox', '.cmbox',
          '.noprint', '.printfooter', '.catlinks', '.reference', '.reflist', '.references', '.vector-toc', '#toc', '.toc',
          '.main-top-header', '.main-footer', '.main-box-header', '.nomobile', '.mw-ui-button', '.cdx-button', '.main-cdx-button-link'
        ].join(',');
        var junk = clone.querySelectorAll(junkSel);
        for (var j = 0; j < junk.length; j++) {
          if (junk[j].parentNode) junk[j].parentNode.removeChild(junk[j]);
        }
        function isCSSNoise(s) {
          if (!s) return true;
          if (/^\\s*[.#@][a-zA-Z0-9_-].*\\{/.test(s)) return true;
          if (/\\{[^}]*:[^;]+;/.test(s) && (s.indexOf('background') !== -1 || s.indexOf('font-') !== -1 || s.indexOf('display:') !== -1 || s.indexOf('border') !== -1 || s.indexOf('var(--') !== -1 || s.indexOf('color:') !== -1 || s.indexOf('padding') !== -1 || s.indexOf('margin') !== -1)) return true;
          if (s.indexOf('.mw-parser-output') !== -1 || s.indexOf('@media') !== -1 || s.indexOf('body.skin-') !== -1) return true;
          return false;
        }
        var nodes = clone.querySelectorAll('h1, h2, h3, h4, p, blockquote, li');
        for (var i = 0; i < nodes.length && paras.length < 360; i++) {
          var el = nodes[i];
          var tag = (el.tagName || 'p').toLowerCase();
          if (tag === 'li' && el.closest && el.closest('table, .toc, .vector-toc, .navbox, .infobox, .mw-references-wrap')) continue;
          if (tag === 'p' && el.closest && el.closest('.infobox, .navbox, .sidebar, .ambox')) continue;
          var t = (el.textContent || '')
            .replace(/\\[\\s*(?:править|edit|\\d+|источник[^\\]]*|citation needed)\\s*\\]/gi, '')
            .replace(/\\s+/g, ' ')
            .trim();
          if (t.length < 3) continue;
          if (tag === 'li' && t.length < 18 && !/[.!?]/.test(t)) continue;
          if (isCSSNoise(t)) continue;
          if (tag === 'h1' && t === title) continue;
          if (seen[t]) continue;
          seen[t] = true;
          paras.push(tag + '::' + t);
        }
      }
      if (paras.length === 0) {
        paras.push('p::Не удалось извлечь текст статьи.');
      }
      return JSON.stringify({ title: title || 'Статья', blocks: paras });
    })();
    """

    // Mobile viewport & CSS adaptation for classic PC-style .onion and legacy HTML sites
    static func mobileViewportAdaptScriptSource(enabled: Bool) -> String {
        let flag = enabled ? "true" : "false"
        return #"""
        (function() {
          var STYLE_ID = '__darkonion-mobile-adapt-css';
          function isAlreadyMobileResponsive() {
            var metas = document.querySelectorAll('meta[name="viewport"]');
            for (var i = 0; i < metas.length; i++) {
              var c = (metas[i].getAttribute('content') || '').toLowerCase();
              if (c.indexOf('device-width') !== -1) {
                return true;
              }
            }
            return false;
          }
          function ensureMobileViewport() {
            var head = document.head || document.documentElement;
            if (!head) return false;
            var meta = document.querySelector('meta[name="viewport"]');
            var hadDeviceWidth = false;
            if (meta) {
              var c = (meta.getAttribute('content') || '').toLowerCase();
              hadDeviceWidth = c.indexOf('device-width') !== -1;
              if (!hadDeviceWidth) {
                meta.setAttribute('data-do-orig-vp', meta.getAttribute('content') || '');
                meta.setAttribute('content', 'width=device-width, initial-scale=1.0, maximum-scale=5.0, viewport-fit=cover');
                return true;
              }
              return false;
            }
            var m = document.createElement('meta');
            m.name = 'viewport';
            m.setAttribute('data-do-injected', '1');
            m.content = 'width=device-width, initial-scale=1.0, maximum-scale=5.0, viewport-fit=cover';
            head.appendChild(m);
            return true;
          }
          function applyAdaptCSS(forceAllOnion) {
            if (document.getElementById(STYLE_ID)) return;
            var host = (location.hostname || '').toLowerCase();
            var isOnion = host.endsWith('.onion');
            var style = document.createElement('style');
            style.id = STYLE_ID;
            var rules = [
              'html, body { -webkit-text-size-adjust: 100% !important; max-width: 100vw !important; overflow-x: hidden !important; }',
              'body { padding-left: 6px; padding-right: 6px; box-sizing: border-box !important; }',
              'img, video { max-width: 100% !important; height: auto !important; }',
              'iframe, embed, object, svg { max-width: 100% !important; }',
              'pre, code { max-width: 100% !important; overflow-x: auto !important; white-space: pre-wrap; word-break: break-word; }',
              'input[type="text"], input[type="search"], input[type="url"], input[type="password"], textarea, select { max-width: 100% !important; box-sizing: border-box !important; font-size: max(15px, 1em) !important; }',
              'table { max-width: 100% !important; }',
              'div, section, main, article, header, footer, form, center { max-width: 100% !important; box-sizing: border-box !important; }'
            ];
            if (isOnion || forceAllOnion) {
              rules.push('table[width], td[width], th[width] { width: auto !important; max-width: 100% !important; }');
              rules.push('div[style*="width:"], form[style*="width:"] { max-width: 100% !important; }');
              rules.push('body { font-size: max(14.5px, 1em); line-height: 1.45; }');
              rules.push('a { word-break: break-word; }');
            }
            style.textContent = rules.join('\n');
            (document.head || document.documentElement).appendChild(style);
          }
          function run(active) {
            if (!active) {
              var s = document.getElementById(STYLE_ID);
              if (s && s.parentNode) s.parentNode.removeChild(s);
              var inj = document.querySelector('meta[name="viewport"][data-do-injected="1"]');
              if (inj && inj.parentNode) inj.parentNode.removeChild(inj);
              var mod = document.querySelector('meta[name="viewport"][data-do-orig-vp"]');
              if (mod) {
                mod.setAttribute('content', mod.getAttribute('data-do-orig-vp') || '');
                mod.removeAttribute('data-do-orig-vp');
              }
              return;
            }
            var host = (location.hostname || '').toLowerCase();
            var isOnion = host.endsWith('.onion');
            var alreadyMobile = isAlreadyMobileResponsive();
            var patchedVP = ensureMobileViewport();
            // Adapt ANY page missing a responsive viewport, rewritten from PC width, or overflowing horizontally
            if (!alreadyMobile || patchedVP) {
              applyAdaptCSS(true);
            } else {
              var checkOverflow = function() {
                if (!window.__doMobileAdaptActive) return;
                if (document.documentElement && document.documentElement.scrollWidth > window.innerWidth + 16) {
                  applyAdaptCSS(isOnion);
                }
              };
              setTimeout(checkOverflow, 140);
              setTimeout(checkOverflow, 900);
            }
          }
          window.__darkOnionSetMobileAdapt = function(active) {
            window.__doMobileAdaptActive = !!active;
            run(active);
          };
          window.__doMobileAdaptActive = \#(flag);
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', function() { run(\#(flag)); }, { once: true });
          } else {
            run(\#(flag));
          }
        })();
        """#
    }

    // Cosmetic annoyance blocker: hides "open in app" banners, push prompts, sticky promo overlays & newsletter popups
    static let annoyanceBlockerScriptSource: String = #"""
    (function() {
      if (window.__doAnnoyanceHide) return;
      window.__doAnnoyanceHide = true;
      var style = document.createElement('style');
      style.textContent = `
        [class*="smartbanner"], [id*="smartbanner"], .apple-app-banner, [class*="app-banner"],
        [class*="open-in-app"], [id*="open-in-app"], [class*="push-prompt"], [id*="onesignal-slidedown"],
        .onesignal-bell-container, [class*="newsletter-popup"], [class*="newsletter-modal"],
        [class*="subscribe-overlay"], [class*="exit-intent"], [class*="sticky-footer-ad"],
        [class*="promo-banner-fixed"], [id*="interstitial-ad"], [class*="interstitial-overlay"],
        iframe[src*="recaptcha/api2/anchor"] + div {
          display: none !important;
          visibility: hidden !important;
          pointer-events: none !important;
        }
      `;
      (document.head || document.documentElement).appendChild(style);
    })();
    """#

    // Lightweight anti-fingerprinting shield (preserves site usability while obscuring identifying entropy)
    static let antiFingerprintingScriptSource: String = #"""
    (function() {
      if (window.__doAntiFP) return;
      window.__doAntiFP = true;
      try {
        Object.defineProperty(navigator, 'webdriver', { get: function() { return false; }, configurable: true });
        if (navigator.hardwareConcurrency && navigator.hardwareConcurrency > 4) {
          Object.defineProperty(navigator, 'hardwareConcurrency', { get: function() { return 4; }, configurable: true });
        }
        if (navigator.deviceMemory && navigator.deviceMemory > 4) {
          Object.defineProperty(navigator, 'deviceMemory', { get: function() { return 4; }, configurable: true });
        }
        if (navigator.plugins) {
          Object.defineProperty(navigator, 'plugins', { get: function() { return []; }, configurable: true });
        }
        var origToDataURL = HTMLCanvasElement.prototype.toDataURL;
        HTMLCanvasElement.prototype.toDataURL = function() {
          try {
            if (this.width > 0 && this.width <= 300 && this.height > 0 && this.height <= 120) {
              var ctx = this.getContext('2d');
              if (ctx) {
                var img = ctx.getImageData(0, 0, Math.min(2, this.width), 1);
                img.data[0] = (img.data[0] ^ 1);
                ctx.putImageData(img, 0, 0);
              }
            }
          } catch(e) {}
          return origToDataURL.apply(this, arguments);
        };
      } catch(e) {}
    })();
    """#

    // Global Privacy Control (GPC) & Do Not Track signal
    static let gpcAndDNTScriptSource: String = #"""
    (function() {
      if (window.__doGPCDNT) return;
      window.__doGPCDNT = true;
      try {
        Object.defineProperty(navigator, 'globalPrivacyControl', { get: function() { return true; }, configurable: true });
        Object.defineProperty(navigator, 'doNotTrack', { get: function() { return '1'; }, configurable: true });
      } catch(e) {}
    })();
    """#

    // Distraction Control style Hide Elements picker ("start" | "commit" | "cancel")
    static func hideElementPickerScriptSource(action: String, hideLabel: String = "Скрыть", accentHex: String = "0A84FF") -> String {
        let safeAction: String
        switch action {
        case "start", "commit", "cancel": safeAction = action
        default: safeAction = "commit"
        }
        let safeLabel = hideLabel == "Hide" ? "Hide" : "Скрыть"
        let cleanHex = accentHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let validHex = (cleanHex.count == 6 && cleanHex.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil) ? cleanHex : "0A84FF"
        var rgbVal: UInt64 = 0
        Scanner(string: validHex).scanHexInt64(&rgbVal)
        let ar = Int((rgbVal >> 16) & 0xFF)
        let ag = Int((rgbVal >> 8) & 0xFF)
        let ab = Int(rgbVal & 0xFF)
        return #"""
        (function() {
          var STYLE_ID = '__darkonion-hide-picker-style';
          var ACTION = "\#(safeAction)";
          var HIDE_LABEL = "\#(safeLabel)";
          var ACCENT = "#\#(validHex)";
          var ACCENT_RGBA = "\#(ar),\#(ag),\#(ab)";
          if (!window.__doHidePickerState) {
            window.__doHidePickerState = {
              active: false,
              handler: null,
              scrollHandler: null,
              resizeHandler: null,
              selected: null,
              frame: null,
              btn: null,
              hiddenStack: [],
              hideTimers: []
            };
          }
          var st = window.__doHidePickerState;
          if (!st.hideTimers) st.hideTimers = [];

          function notifyCount() {
            try {
              window.webkit.messageHandlers.darkOnionClient.postMessage({
                hideElementsCount: st.hiddenStack ? st.hiddenStack.length : 0
              });
            } catch(e) {}
          }

          function removeOverlay() {
            if (st.frame && st.frame.parentNode) st.frame.parentNode.removeChild(st.frame);
            if (st.btn && st.btn.parentNode) st.btn.parentNode.removeChild(st.btn);
            st.frame = null;
            st.btn = null;
            st.selected = null;
          }

          function cleanupListeners() {
            if (st.handler) {
              document.removeEventListener('click', st.handler, true);
              st.handler = null;
            }
            if (st.scrollHandler) {
              window.removeEventListener('scroll', st.scrollHandler, true);
              st.scrollHandler = null;
            }
            if (st.resizeHandler) {
              window.removeEventListener('resize', st.resizeHandler, true);
              st.resizeHandler = null;
            }
            var old = document.getElementById(STYLE_ID);
            if (old && old.parentNode) old.parentNode.removeChild(old);
            removeOverlay();
            st.active = false;
          }

          function positionOverlay() {
            var el = st.selected;
            if (!el || !el.isConnected || !st.frame || !st.btn) {
              removeOverlay();
              return;
            }
            var r = el.getBoundingClientRect();
            if (r.width < 4 || r.height < 4) {
              removeOverlay();
              return;
            }
            var vw = window.innerWidth || 390;
            var vh = window.innerHeight || 844;
            var pad = 3;
            var left = Math.max(2, r.left - pad);
            var top = Math.max(2, r.top - pad);
            var width = Math.min(vw - left - 2, r.width + pad * 2);
            var height = Math.min(vh - top - 2, r.height + pad * 2);
            st.frame.style.left = left.toFixed(1) + 'px';
            st.frame.style.top = top.toFixed(1) + 'px';
            st.frame.style.width = Math.max(12, width).toFixed(1) + 'px';
            st.frame.style.height = Math.max(12, height).toFixed(1) + 'px';

            var btnW = 104;
            var btnH = 38;
            var btnLeft = Math.max(12, Math.min(vw - btnW - 12, left + width / 2 - btnW / 2));
            var safeBottom = vh - 118;
            var btnTop;
            if (r.bottom + 10 + btnH <= safeBottom) {
              btnTop = r.bottom + 10;
            } else if (r.top - btnH - 10 >= 56) {
              btnTop = r.top - btnH - 10;
            } else {
              btnTop = Math.max(64, Math.min(safeBottom - btnH, r.top + r.height / 2 - btnH / 2));
            }
            st.btn.style.left = btnLeft.toFixed(1) + 'px';
            st.btn.style.top = btnTop.toFixed(1) + 'px';
          }

          function hideSelected() {
            var el = st.selected;
            if (!el || el === document.body || el === document.documentElement) return;
            var entry = {
              el: el,
              display: el.style.display,
              opacity: el.style.opacity,
              transform: el.style.transform,
              transition: el.style.transition
            };
            st.hiddenStack.push(entry);
            removeOverlay();
            try {
              el.style.transition = 'opacity 0.22s cubic-bezier(0.22,1,0.36,1), transform 0.22s cubic-bezier(0.22,1,0.36,1)';
              el.style.opacity = '0';
              el.style.transform = 'scale(0.95)';
              var tid = setTimeout(function() {
                if (st.hiddenStack.indexOf(entry) !== -1) {
                  el.style.display = 'none';
                }
              }, 210);
              st.hideTimers.push(tid);
            } catch(err) {
              el.style.display = 'none';
            }
            notifyCount();
          }

          function selectElement(el) {
            if (!el || el === document.body || el === document.documentElement) return;
            if (st.selected === el && st.frame) return;
            removeOverlay();
            st.selected = el;

            var frame = document.createElement('div');
            frame.setAttribute('data-do-picker', '1');
            frame.style.cssText = 'position:fixed;z-index:2147483645;pointer-events:none;border:2.5px solid ' + ACCENT + ';background:rgba(' + ACCENT_RGBA + ',0.15);border-radius:10px;box-shadow:0 0 0 1px rgba(255,255,255,0.35) inset,0 8px 24px rgba(' + ACCENT_RGBA + ',0.30);transition:all 0.16s cubic-bezier(0.22,1,0.36,1);box-sizing:border-box;';

            var btn = document.createElement('button');
            btn.type = 'button';
            btn.setAttribute('data-do-picker', '1');
            btn.textContent = HIDE_LABEL;
            btn.style.cssText = 'position:fixed;z-index:2147483646;min-width:104px;height:38px;padding:0 18px;border:none;border-radius:999px;background:' + ACCENT + ';color:#FFFFFF;font:600 15px/1 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:-0.01em;box-shadow:0 8px 22px rgba(' + ACCENT_RGBA + ',0.48),0 0 0 1px rgba(255,255,255,0.28) inset;cursor:pointer;-webkit-tap-highlight-color:transparent;display:flex;align-items:center;justify-content:center;';
            btn.addEventListener('click', function(ev) {
              ev.preventDefault();
              ev.stopPropagation();
              if (ev.stopImmediatePropagation) ev.stopImmediatePropagation();
              hideSelected();
            }, true);

            (document.body || document.documentElement).appendChild(frame);
            (document.body || document.documentElement).appendChild(btn);
            st.frame = frame;
            st.btn = btn;
            positionOverlay();
          }

          if (ACTION === 'cancel') {
            var timers = st.hideTimers || [];
            for (var t = 0; t < timers.length; t++) { clearTimeout(timers[t]); }
            st.hideTimers = [];
            var stack = st.hiddenStack || [];
            for (var i = stack.length - 1; i >= 0; i--) {
              var item = stack[i];
              try {
                item.el.style.display = item.display || '';
                item.el.style.opacity = item.opacity || '';
                item.el.style.transform = item.transform || '';
                item.el.style.transition = item.transition || '';
              } catch(e) {}
            }
            st.hiddenStack = [];
            cleanupListeners();
            notifyCount();
            return 'cancelled';
          }

          if (ACTION === 'commit') {
            st.hideTimers = [];
            st.hiddenStack = [];
            cleanupListeners();
            return 'committed';
          }

          cleanupListeners();
          st.hiddenStack = [];
          st.active = true;
          var style = document.createElement('style');
          style.id = STYLE_ID;
          style.textContent = '* { cursor: crosshair !important; -webkit-user-select: none !important; user-select: none !important; }';
          (document.head || document.documentElement).appendChild(style);

          st.handler = function(e) {
            if (!st.active) return;
            var el = e.target;
            if (!el) return;
            if (el.getAttribute && el.getAttribute('data-do-picker') === '1') return;
            if (el.closest && el.closest('[data-do-picker="1"]')) return;
            e.preventDefault();
            e.stopPropagation();
            if (e.stopImmediatePropagation) e.stopImmediatePropagation();
            if (el === document.body || el === document.documentElement) {
              removeOverlay();
              return;
            }
            selectElement(el);
          };
          st.scrollHandler = function() {
            if (st.selected) positionOverlay();
          };
          st.resizeHandler = function() {
            if (st.selected) positionOverlay();
          };
          document.addEventListener('click', st.handler, true);
          window.addEventListener('scroll', st.scrollHandler, true);
          window.addEventListener('resize', st.resizeHandler, true);
          notifyCount();
          return 'started';
        })();
        """#
    }

    // Aura Block Pro: Cosmetic filtering for leftover empty ad slots, sponsored cards & promo strips
    static let cosmeticFilteringScriptSource: String = #"""
    (function() {
      if (window.__doCosmeticFilter) return;
      window.__doCosmeticFilter = true;
      var style = document.createElement('style');
      style.id = '__do-cosmetic-style';
      style.textContent = `
        ins.adsbygoogle, [data-ad-client], [data-ad-slot], [data-ad-zone], [data-adunit],
        [id^="div-gpt-ad"], [id^="google_ads_"], [id^="taboola-"], [id^="outbrain_widget_"],
        .OUTBRAIN, .taboola-placeholder, .mgid-widget, .ad-placeholder, .ad-slot, .ad-wrapper,
        .ad-unit, .ad-block, .advertisement, .sponsored-content, .sponsored-post, .native-ad,
        .promoted-tweet, [data-testid="placementTracking"], [aria-label="Advertisement"],
        [class*="banner-container-ad"], [class*="ad-sticky"], [class*="bottom-ad-bar"],
        [class*="floating-banner-ad"], [class*="dfp-ad"], [class*="yan-banner"],
        aside[class*="ad-"], div[class*="commercial-unit"], .yandex_rtb_R-A, [id^="yandex_rtb_"],
        [class*="DirectBanner"], [class*="promo-floating"], [class*="adfox-"] {
          display: none !important;
          visibility: hidden !important;
          height: 0 !important;
          min-height: 0 !important;
          max-height: 0 !important;
          margin: 0 !important;
          padding: 0 !important;
          overflow: hidden !important;
          pointer-events: none !important;
        }
      `;
      (document.head || document.documentElement).appendChild(style);
      var timer = null;
      function collapseEmptyFrames() {
        try {
          var ads = document.querySelectorAll('iframe[src*="doubleclick"],iframe[src*="googlesyndication"],iframe[src*="adnxs"],iframe[src*="exosrv"],iframe[src*="realsrv"],iframe[src*="juicyads"],iframe[src*="trafficjunky"],iframe[src*="adsterra"],iframe[src*="mgid"],iframe[src*="yandex.ru/ads"]');
          for (var i = 0; i < ads.length; i++) {
            var el = ads[i];
            el.style.setProperty('display', 'none', 'important');
            el.style.setProperty('height', '0', 'important');
          }
        } catch(e) {}
      }
      function scheduleSweep() {
        if (timer) return;
        timer = setTimeout(function() {
          timer = null;
          collapseEmptyFrames();
        }, 450);
      }
      document.addEventListener('DOMContentLoaded', collapseEmptyFrames, { once: true });
      if (window.MutationObserver) {
        var obs = new MutationObserver(scheduleSweep);
        var startObs = function() {
          if (document.body) obs.observe(document.body, { childList: true, subtree: true });
        };
        if (document.body) startObs();
        else document.addEventListener('DOMContentLoaded', startObs, { once: true });
      }
    })();
    """#

    // Aura Block Pro: Video ad shield (blocks VAST/IMA/mid-roll fetch/XHR, hides overlay banners, auto-clicks Skip)
    static let videoAdShieldScriptSource: String = #"""
    (function() {
      if (window.__doVideoAdShield) return;
      window.__doVideoAdShield = true;
      var adRe = /(\/vast(\.xml|\?|_|-)|\/vpaid|ima3?\.js|doubleclick\.net\/gampad|pubads\.g\.doubleclick|googlesyndication\.com\/pagead|exosrv\.com\/.*vast|syndication\.exosrv|adserver.*preroll|\/midroll|\/preroll[-_]?ad|ad_tag=|vast_tag=|yandex\.ru\/ads\/video)/i;
      function emitAdBlocked() {
        try { window.webkit.messageHandlers.darkOnionStats.postMessage({ blocked: 1 }); } catch(e) {}
      }
      try {
        var origFetch = window.fetch;
        if (typeof origFetch === 'function') {
          window.fetch = function(input) {
            try {
              var u = typeof input === 'string' ? input : (input && input.url ? input.url : '');
              if (u && adRe.test(u)) {
                emitAdBlocked();
                return Promise.resolve(new Response(null, { status: 204, statusText: 'No Content' }));
              }
            } catch(e) {}
            return origFetch.apply(this, arguments);
          };
        }
      } catch(e) {}
      try {
        var origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, url) {
          this.__doSkipXHR = false;
          try {
            if (url && adRe.test(String(url))) {
              this.__doSkipXHR = true;
              emitAdBlocked();
              return origOpen.call(this, method, 'about:blank', true);
            }
          } catch(e) {}
          return origOpen.apply(this, arguments);
        };
        var origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function() {
          if (this.__doSkipXHR) {
            try { this.abort(); } catch(e) {}
            return;
          }
          return origSend.apply(this, arguments);
        };
      } catch(e) {}
      function injectStyle() {
        var root = document.head || document.documentElement;
        if (!root) return false;
        var style = document.createElement('style');
        style.textContent = `
          .ytp-ad-overlay-container, .ytp-ad-text-overlay, .video-ads, .ima-ad-container,
          .vjs-ad-playing .vjs-ad-overlay, .preroll-overlay, .video-ad-overlay,
          [class*="player-ad-overlay"], [class*="vast-overlay"], [id*="ima-container"] {
            display: none !important;
            pointer-events: none !important;
          }
        `;
        root.appendChild(style);
        return true;
      }
      if (!injectStyle()) {
        document.addEventListener('DOMContentLoaded', injectStyle, { once: true });
      }
      var skipSelectors = [
        '.ytp-ad-skip-button', '.ytp-ad-skip-button-modern', '.ytp-skip-ad-button',
        '.videoAdUiSkipButton', '.jw-skippable .jw-skip'
      ];
      function trySkipAds() {
        try {
          if (!document.querySelector('video')) return;
          for (var i = 0; i < skipSelectors.length; i++) {
            var btn = document.querySelector(skipSelectors[i]);
            if (btn && btn.offsetParent !== null && typeof btn.click === 'function') {
              btn.click();
              emitAdBlocked();
            }
          }
          var ytAd = document.querySelector('.ad-showing video');
          if (ytAd && ytAd.duration && isFinite(ytAd.duration) && ytAd.currentTime < ytAd.duration - 0.1) {
            ytAd.muted = true;
            ytAd.currentTime = ytAd.duration;
          }
        } catch(e) {}
      }
      setInterval(trySkipAds, 1100);
    })();
    """#

    // Aura Block Pro: Anti-adblock wall & scroll-lock bypass
    static let antiAdblockBypassScriptSource: String = #"""
    (function() {
      if (window.__doAntiAdblockBypass) return;
      window.__doAntiAdblockBypass = true;
      try {
        Object.defineProperty(window, 'canRunAds', { get: function() { return true; }, configurable: true });
        Object.defineProperty(window, 'isAdBlockActive', { get: function() { return false; }, configurable: true });
        Object.defineProperty(window, 'adBlockDetected', { get: function() { return false; }, configurable: true });
        Object.defineProperty(window, 'fuckAdBlock', {
          value: { onDetected: function() { return this; }, onNotDetected: function(cb) { if (typeof cb === 'function') cb(); return this; }, check: function() { return false; }, clearEvent: function() {} },
          configurable: true,
          writable: false
        });
      } catch(e) {}
      var wallStyle = document.createElement('style');
      wallStyle.textContent = `
        [class*="adblock-modal"], [id*="adblock-modal"], [class*="adblock-overlay"], [id*="adblock-overlay"],
        [class*="adblock-wall"], [class*="adblock-notice"], [class*="adblock-banner"],
        [class*="adb-overlay"], [class*="fc-ab-root"], .fc-dialog-overlay, .tp-modal-open .tp-backdrop,
        [class*="disable-adblock"], [id*="disable-adblock"], [class*="anti-adblock"] {
          display: none !important;
          visibility: hidden !important;
          pointer-events: none !important;
        }
        html.fc-ab-dialog-open, body.fc-ab-dialog-open, body.adblock-open {
          overflow: auto !important;
          position: static !important;
        }
      `;
      (document.head || document.documentElement).appendChild(wallStyle);
      function unlockScroll() {
        try {
          var modals = document.querySelectorAll('[role="dialog"], [class*="overlay"], [class*="modal"]');
          for (var i = 0; i < modals.length; i++) {
            var m = modals[i];
            var txt = (m.textContent || '').toLowerCase();
            if (txt.length > 12 && txt.length < 900 && (
              (txt.indexOf('adblock') !== -1 || txt.indexOf('ad blocker') !== -1 || txt.indexOf('блокировщик') !== -1) &&
              (txt.indexOf('disable') !== -1 || txt.indexOf('whitelist') !== -1 || txt.indexOf('turn off') !== -1 || txt.indexOf('отключите') !== -1 || txt.indexOf('добавьте в исключ') !== -1)
            )) {
              m.style.setProperty('display', 'none', 'important');
              if (document.body) document.body.style.overflow = 'auto';
              if (document.documentElement) document.documentElement.style.overflow = 'auto';
            }
          }
        } catch(e) {}
      }
      document.addEventListener('DOMContentLoaded', function() {
        unlockScroll();
        setTimeout(unlockScroll, 1200);
        setTimeout(unlockScroll, 3000);
      }, { once: true });
    })();
    """#

    // Aura Block Pro: Push notification & newsletter subscription prompt blocker
    static let pushPromptBlockerScriptSource: String = #"""
    (function() {
      if (window.__doPushBlocker) return;
      window.__doPushBlocker = true;
      try {
        if (window.Notification) {
          Object.defineProperty(Notification, 'permission', { get: function() { return 'denied'; }, configurable: true });
          Notification.requestPermission = function(cb) {
            if (typeof cb === 'function') { try { cb('denied'); } catch(e) {} }
            return Promise.resolve('denied');
          };
        }
        if (window.PushManager && PushManager.prototype) {
          PushManager.prototype.subscribe = function() {
            return Promise.reject(new DOMException('Push blocked by Aura Block', 'NotAllowedError'));
          };
        }
      } catch(e) {}
      var style = document.createElement('style');
      style.textContent = `
        #onesignal-slidedown-container, .onesignal-slidedown-container, .onesignal-bell-container,
        [class*="push-subscribe"], [id*="push-subscribe"], [class*="webpush-prompt"],
        [class*="notification-prompt"], [id*="notification-prompt"], [class*="gravitec"],
        [class*="sendpulse-prompt"], [class*="pushcrew"], [class*="popmechanic-"],
        [class*="subscribe-modal"], [id*="subscribe-popup"], [class*="newsletter-overlay"] {
          display: none !important;
          visibility: hidden !important;
          pointer-events: none !important;
        }
      `;
      (document.head || document.documentElement).appendChild(style);
    })();
    """#
}
