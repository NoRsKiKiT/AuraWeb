import Foundation

/// Dedicated Safari-grade DOM + Attribute + Retina Canvas Image OCR translation script.
/// Lives in its own file so ContentBlockerService.swift remains 100% untouched.
enum PageTranslationScript {
    static func livePageTranslateScriptSource(
        target: String,
        translateImages: Bool = true
    ) -> String {
        let allowed: Set<String> = ["ru", "en", "uk", "de", "fr", "es", "it", "pt", "ja", "ko", "zh-Hans", "zh-Hant", "tr", "pl", "ar"]
        let safeTarget = allowed.contains(target) ? target : "ru"
        let imgFlag = translateImages ? "true" : "false"
        return #"""
        (function() {
          var targetLang = "\#(safeTarget)";
          var doImages = \#(imgFlag);

          if (window.__doTranslateActive) {
            var prevLang = window.__doTranslateLang;
            if (prevLang === targetLang) {
              if (window.__doRestoreOriginal) window.__doRestoreOriginal(true);
              return 'restored';
            }
            if (window.__doRestoreOriginal) window.__doRestoreOriginal(false);
          }

          window.__doTranslateActive = true;
          window.__doTranslateLang = targetLang;
          window.__doTranslateImages = doImages;
          window.__doTranslateSession = (window.__doTranslateSession || 0) + 1;
          var mySession = window.__doTranslateSession;
          window.__doOrigTextNodes = [];
          window.__doOrigAttrs = [];
          window.__doSeenNodes = new WeakSet();
          window.__doBatchMap = {};
          window.__doAttrBatchMap = {};
          window.__doTextBatchSeq = 0;
          window.__doPendingBatches = 0;
          window.__doImgRequested = new Set();
          window.__doImgLayers = new Map();
          window.__doLastHref = location.href;

          function notify(payload) {
            try { window.webkit.messageHandlers.darkOnionClient.postMessage(payload); } catch(e) {}
          }
          notify({ pageTranslateState: true, userToggled: true });

          function removeOverlayElement(layer) {
            if (!layer) return;
            try {
              var parent = layer.parentElement;
              if (parent && parent.dataset && parent.dataset.doOrigPos !== undefined) {
                parent.style.position = parent.dataset.doOrigPos;
                delete parent.dataset.doOrigPos;
              }
              layer.remove();
            } catch(e) {}
          }

          function removeAllOverlays() {
            if (window.__doImgLayers) {
              window.__doImgLayers.forEach(function(layer) { removeOverlayElement(layer); });
              window.__doImgLayers.clear();
            }
            var old = document.querySelectorAll('.__do-ocr-layer');
            for (var i = 0; i < old.length; i++) removeOverlayElement(old[i]);
            if (window.__doImgRequested) window.__doImgRequested.clear();
            window.__doImgAttempts = {};
          }

          function pruneDetachedOverlays() {
            if (!window.__doImgLayers) return;
            var toDelete = [];
            window.__doImgLayers.forEach(function(layer, img) {
              if (!document.body || !document.body.contains(img) || !layer.isConnected) {
                removeOverlayElement(layer);
                toDelete.push(img);
              } else {
                positionLayerOverImg(layer, img);
              }
            });
            for (var i = 0; i < toDelete.length; i++) window.__doImgLayers.delete(toDelete[i]);
          }

          function positionLayerOverImg(layer, img) {
            try {
              var parent = layer.parentElement;
              if (!parent) return;
              var ir = img.getBoundingClientRect();
              var pr = parent.getBoundingClientRect();
              if (ir.width < 10 || ir.height < 10) { layer.style.display = 'none'; return; }
              layer.style.display = window.__doTranslateImages ? 'block' : 'none';
              layer.style.left = (ir.left - pr.left) + 'px';
              layer.style.top = (ir.top - pr.top) + 'px';
              layer.style.width = ir.width + 'px';
              layer.style.height = ir.height + 'px';
            } catch(e) {}
          }

          window.__doSetTranslateImages = function(enabled) {
            window.__doTranslateImages = !!enabled;
            doImages = !!enabled;
            if (window.__doImgLayers) {
              window.__doImgLayers.forEach(function(layer, img) {
                layer.style.display = doImages ? 'block' : 'none';
                if (doImages) positionLayerOverImg(layer, img);
              });
            }
            if (doImages && window.__doScanVisibleImages) {
              window.__doScanVisibleImages();
            }
          };

          window.__doApplyTextBatch = function(batchId, translatedArray) {
            if (!window.__doTranslateActive || window.__doTranslateSession !== mySession) return;
            var nodes = window.__doBatchMap[batchId];
            if (nodes && translatedArray) {
              for (var i = 0; i < nodes.length && i < translatedArray.length; i++) {
                var tr = translatedArray[i];
                var target = nodes[i];
                if (!target || !tr) continue;
                if (target.__isAttrRef && target.el) {
                  try { target.el.setAttribute(target.attr, tr); } catch(e) {}
                } else if (target.__isBlockRef && target.first) {
                  target.first.nodeValue = tr;
                  for (var ri = 0; ri < target.rest.length; ri++) {
                    target.rest[ri].node.nodeValue = '';
                  }
                } else {
                  target.nodeValue = tr;
                }
              }
            }
            delete window.__doBatchMap[batchId];
            window.__doPendingBatches = Math.max(0, (window.__doPendingBatches || 1) - 1);
          };

          function parseHexColor(hex, fallback) {
            if (!hex || typeof hex !== 'string') return fallback;
            var m = hex.match(/^#?([0-9a-f]{6})$/i);
            if (!m) return hex;
            var v = parseInt(m[1], 16);
            return 'rgb(' + ((v >> 16) & 255) + ',' + ((v >> 8) & 255) + ',' + (v & 255) + ')';
          }

          function drawRoundedRect(ctx, x, y, w, h, r) {
            var rad = Math.min(r, w * 0.5, h * 0.5);
            ctx.beginPath();
            ctx.moveTo(x + rad, y);
            ctx.lineTo(x + w - rad, y);
            ctx.quadraticCurveTo(x + w, y, x + w, y + rad);
            ctx.lineTo(x + w, y + h - rad);
            ctx.quadraticCurveTo(x + w, y + h, x + w - rad, y + h);
            ctx.lineTo(x + rad, y + h);
            ctx.quadraticCurveTo(x, y + h, x, y + h - rad);
            ctx.lineTo(x, y + rad);
            ctx.quadraticCurveTo(x, y, x + rad, y);
            ctx.closePath();
          }

          function breakLongWord(ctx, word, maxWidth) {
            if (ctx.measureText(word).width <= maxWidth) return [word];
            var parts = [];
            var cur = '';
            for (var i = 0; i < word.length; i++) {
              var ch = word[i];
              var cand = cur + ch + '-';
              if (cur.length >= 2 && ctx.measureText(cand).width > maxWidth) {
                parts.push(cur + '-');
                cur = ch;
              } else {
                cur += ch;
              }
            }
            if (cur) parts.push(cur);
            return parts;
          }

          function wrapTextLines(ctx, text, maxWidth) {
            var words = String(text || '').replace(/\s+/g, ' ').trim().split(' ');
            var lines = [];
            var cur = '';
            for (var i = 0; i < words.length; i++) {
              var w = words[i];
              if (!w) continue;
              var test = cur ? (cur + ' ' + w) : w;
              if (ctx.measureText(test).width <= maxWidth) {
                cur = test;
              } else {
                if (cur) { lines.push(cur); cur = ''; }
                if (ctx.measureText(w).width <= maxWidth) {
                  cur = w;
                } else {
                  var chunks = breakLongWord(ctx, w, maxWidth);
                  for (var ci = 0; ci < chunks.length - 1; ci++) lines.push(chunks[ci]);
                  cur = chunks[chunks.length - 1] || '';
                }
              }
            }
            if (cur) lines.push(cur);
            return lines;
          }

          function renderBlocksOnCanvas(canvas, cssW, cssH, blocks) {
            var dpr = Math.min(3, Math.max(2, window.devicePixelRatio || 2));
            var maxCanvasPx = 2200;
            var scale = Math.min(dpr, maxCanvasPx / Math.max(cssW, cssH, 1));
            var cw = Math.max(2, Math.round(cssW * scale));
            var ch = Math.max(2, Math.round(cssH * scale));
            canvas.width = cw;
            canvas.height = ch;
            var ctx = canvas.getContext('2d');
            if (!ctx) return;
            ctx.clearRect(0, 0, cw, ch);
            ctx.scale(scale, scale);

            for (var bi = 0; bi < blocks.length; bi++) {
              var b = blocks[bi];
              var txt = String(b.t || '').trim();
              if (!txt) continue;

              var bx = b.x * cssW;
              var by = b.y * cssH;
              var bw = Math.max(12, b.w * cssW);
              var bh = Math.max(10, b.h * cssH);
              var isFloating = !!b.fl;
              var bgColor = parseHexColor(b.bg, isFloating ? 'rgba(18,18,22,0.82)' : '#FFFFFF');
              var fgColor = parseHexColor(b.fg, '#111111');
              var linesMeta = Array.isArray(b.lines) && b.lines.length ? b.lines : null;

              // 1) For speech bubbles paint ONE clean soft-padded fill covering the full text block union
              //    (so wrapped Russian never reveals stray English fragments behind line gaps, matching Safari).
              //    For floating/transparent text over artwork keep compact rounded dark scrim.
              ctx.save();
              ctx.fillStyle = bgColor;
              var ux = bx, uy = by, ux2 = bx + bw, uy2 = by + bh;
              if (linesMeta) {
                for (var li = 0; li < linesMeta.length; li++) {
                  var ln = linesMeta[li];
                  var lx0 = ln.x * cssW;
                  var ly0 = ln.y * cssH;
                  var lx1 = lx0 + ln.w * cssW;
                  var ly1 = ly0 + ln.h * cssH;
                  if (lx0 < ux) ux = lx0;
                  if (ly0 < uy) uy = ly0;
                  if (lx1 > ux2) ux2 = lx1;
                  if (ly1 > uy2) uy2 = ly1;
                }
              }
              var padX = isFloating ? 6.0 : 5.0;
              var padY = isFloating ? 4.0 : 3.5;
              var baseW = ux2 - ux;
              var baseH = uy2 - uy;
              // Gently widen narrow speech bubbles (e.g. vertical CJK or "WAIT" -> "ПОДОЖДИ!") so Russian stays readable instead of breaking per letter
              var extraW = (!isFloating && txt.length >= 4 && baseW < baseH * 1.45) ? Math.min(18, Math.max(4, baseW * 0.28)) : 0;
              var mx = Math.max(0, ux - padX - extraW * 0.5);
              var my = Math.max(0, uy - padY);
              var mwBox = Math.min(cssW - mx, baseW + padX * 2 + extraW);
              var mhBox = Math.min(cssH - my, baseH + padY * 2);
              if (!isFloating) {
                ctx.shadowColor = bgColor;
                ctx.shadowBlur = 2.0;
              }
              var cornerR = isFloating ? Math.min(9, mhBox * 0.28) : Math.min(18, Math.min(mwBox, mhBox) * 0.40);

              // 2) Binary-search font size with readable minimum floor so translated Russian is never microscopic
              var innerW = Math.max(18, mwBox - (isFloating ? 8 : 6));
              var innerH = Math.max(12, mhBox - (isFloating ? 5 : 4));
              var lineCountHint = Math.max(1, b.lc || 1);
              var avgLineH = Math.max(10, (b.lh ? b.lh * cssH : bh / lineCountHint));
              var lo = 7.8;
              var hi = Math.min(30, Math.max(lo + 1.5, avgLineH * 1.12));
              var bestSize = lo;
              var weight = isFloating ? '700' : '600';
              ctx.font = weight + ' ' + lo.toFixed(1) + 'px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif';
              var bestLines = wrapTextLines(ctx, txt, innerW);

              for (var step = 0; step < 10; step++) {
                var mid = (lo + hi) * 0.5;
                ctx.font = weight + ' ' + mid.toFixed(1) + 'px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif';
                var wrapped = wrapTextLines(ctx, txt, innerW);
                var lineH = mid * 1.14;
                var totalH = wrapped.length * lineH;
                var maxLineW = 0;
                for (var wi = 0; wi < wrapped.length; wi++) {
                  var mw = ctx.measureText(wrapped[wi]).width;
                  if (mw > maxLineW) maxLineW = mw;
                }
                if (totalH <= innerH && maxLineW <= innerW) {
                  bestSize = mid;
                  bestLines = wrapped;
                  lo = mid;
                } else {
                  hi = mid;
                }
              }

              // Expand pill vertically if Russian wraps onto an extra line at minimum legible size
              var finalLH = bestSize * 1.14;
              var blockTextH = bestLines.length * finalLH;
              var drawH = Math.max(mhBox, Math.min(cssH - my, blockTextH + padY * 2));
              var drawY = Math.max(0, Math.min(cssH - drawH, (my + mhBox * 0.5) - drawH * 0.5));
              drawRoundedRect(ctx, mx, drawY, mwBox, drawH, isFloating ? Math.min(9, drawH * 0.28) : cornerR);
              ctx.fill();
              ctx.restore();

              ctx.save();
              ctx.font = weight + ' ' + bestSize.toFixed(1) + 'px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif';
              ctx.fillStyle = fgColor;
              ctx.textAlign = 'center';
              ctx.textBaseline = 'middle';
              var startY = (drawY + drawH * 0.5) - (blockTextH * 0.5) + (finalLH * 0.5);
              var centerX = mx + mwBox * 0.5;
              for (var ti = 0; ti < bestLines.length; ti++) {
                ctx.fillText(bestLines[ti], centerX, startY + ti * finalLH);
              }
              ctx.restore();
            }
          }

          window.__doApplyImageOverlay = function(imgUrl, blocks) {
            if (!window.__doTranslateActive || window.__doTranslateSession !== mySession || !blocks || !blocks.length) return;
            if (location.href !== window.__doLastHref) {
              window.__doLastHref = location.href;
              removeAllOverlays();
              return;
            }
            var imgs = document.querySelectorAll('img');
            for (var idx = 0; idx < imgs.length; idx++) {
              var img = imgs[idx];
              var src = img.currentSrc || img.src || '';
              if (src !== imgUrl) continue;
              var r = img.getBoundingClientRect();
              if (r.width < 80 || r.height < 60) continue;
              var parent = img.parentElement;
              if (!parent) continue;

              var oldLayer = window.__doImgLayers.get(img);
              if (oldLayer) { removeOverlayElement(oldLayer); window.__doImgLayers.delete(img); }

              var cs = window.getComputedStyle(parent);
              if (cs && cs.position === 'static') {
                parent.dataset.doOrigPos = parent.style.position || '';
                parent.style.position = 'relative';
              }

              var canvas = document.createElement('canvas');
              canvas.className = '__do-ocr-layer';
              canvas.style.position = 'absolute';
              canvas.style.pointerEvents = 'none';
              canvas.style.zIndex = '40';
              canvas.style.display = window.__doTranslateImages ? 'block' : 'none';
              parent.appendChild(canvas);
              positionLayerOverImg(canvas, img);
              renderBlocksOnCanvas(canvas, r.width, r.height, blocks);
              window.__doImgLayers.set(img, canvas);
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
            var attrs = window.__doOrigAttrs || [];
            for (var ai = 0; ai < attrs.length; ai++) {
              try { attrs[ai].el.setAttribute(attrs[ai].attr, attrs[ai].orig); } catch(e) {}
            }
            window.__doOrigTextNodes = [];
            window.__doOrigAttrs = [];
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
            SCRIPT:1, STYLE:1, NOSCRIPT:1, CODE:1, PRE:1, TEXTAREA:1, SVG:1,
            MATH:1, KBD:1, SAMP:1, VAR:1, TITLE:1, CANVAS:1
          };
          var blockTags = {
            P:1, H1:1, H2:1, H3:1, H4:1, H5:1, H6:1, LI:1, TD:1, TH:1, BLOCKQUOTE:1,
            FIGCAPTION:1, LABEL:1, BUTTON:1, A:1, SUMMARY:1, DT:1, DD:1, CAPTION:1, NAV:1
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
            if (parent.closest && parent.closest('.__do-ocr-layer, .notranslate, [translate="no"], [contenteditable="true"], code, pre, kbd, samp, svg, math, script, style, noscript')) return true;
            if (isIconFontElement(parent)) return true;
            try {
              var st = window.getComputedStyle(parent);
              if (st && (st.display === 'none' || st.visibility === 'hidden')) return true;
            } catch(e) {}
            return false;
          }

          function shouldSkipText(val) {
            if (!val || val.length < 2 || val.length > 2400) return true;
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

          function collectTranslatableAttributes(root, enqueue) {
            if (!root || !root.querySelectorAll) return;
            var els = root.querySelectorAll('input[placeholder], textarea[placeholder], input[type="button"], input[type="submit"], input[type="reset"], [aria-label], [title]');
            for (var i = 0; i < els.length; i++) {
              var el = els[i];
              if (el.closest && el.closest('.__do-ocr-layer, .notranslate, [translate="no"]')) continue;
              var checks = ['placeholder', 'aria-label', 'title'];
              if (el.tagName === 'INPUT' && /^(button|submit|reset)$/i.test(el.type || '')) checks.push('value');
              for (var ci = 0; ci < checks.length; ci++) {
                var attr = checks[ci];
                var key = '__doAttr_' + attr;
                if (el[key]) continue;
                var val = el.getAttribute(attr);
                if (!val) continue;
                var trimmed = val.trim();
                if (shouldSkipText(trimmed)) continue;
                el[key] = true;
                window.__doOrigAttrs.push({ el: el, attr: attr, orig: val });
                enqueue({ node: { __isAttrRef: true, el: el, attr: attr }, text: trimmed }, el);
              }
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
                if (rect.bottom >= -180 && rect.top <= vh + 420) visibleItems.push(entry);
                else offscreenItems.push(entry);
              } else {
                visibleItems.push(entry);
              }
            }

            // Pass 1: block-level coherent sentences
            for (var bIdx = 0; bIdx < roots.length; bIdx++) {
              var broot = roots[bIdx];
              if (!broot || (broot.nodeType !== 1 && broot.nodeType !== 9)) continue;
              if (window.__doOrigTextNodes.length >= 2800) break;
              collectTranslatableAttributes(broot, enqueueEntry);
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
                if (window.__doOrigTextNodes.length >= 2800) break;
              }
            }

            // Pass 2: standalone text nodes outside block tags (e.g. "4 of 17", "REMOVE ADS")
            for (var rIdx = 0; rIdx < roots.length; rIdx++) {
              if (window.__doOrigTextNodes.length >= 2800) break;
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
                if (shouldSkipParent(parent) || parent.tagName === 'INPUT' || parent.tagName === 'SELECT' || parent.tagName === 'OPTION') continue;
                var raw = n.nodeValue || '';
                var val = raw.trim();
                if (shouldSkipText(val)) continue;
                window.__doSeenNodes.add(n);
                window.__doOrigTextNodes.push({ node: n, orig: raw });
                enqueueEntry({ node: n, text: raw }, parent);
                if (window.__doOrigTextNodes.length >= 2800) break;
              }
            }
            dispatchBatches(visibleItems.concat(offscreenItems), useViewportPriority ? 20 : 48, 48);
          }

          function tryCanvasDataURL(img) {
            try {
              if (!img.complete || img.naturalWidth < 110 || img.naturalHeight < 75) return null;
              var maxCanvasW = 1600;
              var scale = Math.min(1, maxCanvasW / img.naturalWidth);
              var cw = Math.max(1, Math.round(img.naturalWidth * scale));
              var ch = Math.max(1, Math.round(img.naturalHeight * scale));
              var c = document.createElement('canvas');
              c.width = cw; c.height = ch;
              var ctx = c.getContext('2d');
              if (!ctx) return null;
              ctx.imageSmoothingEnabled = true;
              ctx.fillStyle = '#FFFFFF';
              ctx.fillRect(0, 0, cw, ch);
              ctx.drawImage(img, 0, 0, cw, ch);
              var out = c.toDataURL('image/jpeg', 0.88);
              if (out && out.length > 100 && out.length <= 2800000) return out;
            } catch(e) {}
            return null;
          }

          window.__doImgAttempts = window.__doImgAttempts || {};
          window.__doMarkImageFailed = function(url) {
            if (!url || !window.__doImgRequested) return;
            var n = (window.__doImgAttempts && window.__doImgAttempts[url]) || 1;
            if (n < 2) {
              window.__doImgRequested.delete(url);
            }
          };

          function requestImageOCR(img) {
            if (!window.__doTranslateActive || !window.__doTranslateImages || window.__doTranslateSession !== mySession) return;
            var src = img.currentSrc || img.src || '';
            if (!src || !/^https?:\/\//i.test(src)) return;
            if (window.__doImgRequested.has(src)) return;
            var r = img.getBoundingClientRect();
            if (r.width < 110 || r.height < 80) return;
            if (!img.complete) {
              img.addEventListener('load', function() { requestImageOCR(img); }, { once: true });
              return;
            }
            window.__doImgAttempts[src] = ((window.__doImgAttempts[src]) || 0) + 1;
            window.__doImgRequested.add(src);
            var inline = tryCanvasDataURL(img);
            if (inline) {
              notify({ translateImageURL: { url: src, target: targetLang, dataURL: inline } });
              return;
            }
            // Fetch inside WKWebView context so request stays inside WebKit cache + Tor proxy!
            try {
              fetch(src, { credentials: 'include' }).then(function(resp) {
                if (!resp.ok) throw new Error('status');
                return resp.blob();
              }).then(function(blob) {
                if (!blob || blob.size > 3000000 || !window.__doTranslateActive) {
                  notify({ translateImageURL: { url: src, target: targetLang } });
                  return;
                }
                var fr = new FileReader();
                fr.onloadend = function() {
                  var dataURL = (typeof fr.result === 'string' && fr.result.length <= 3500000) ? fr.result : '';
                  notify({ translateImageURL: { url: src, target: targetLang, dataURL: dataURL } });
                };
                fr.onerror = function() {
                  notify({ translateImageURL: { url: src, target: targetLang } });
                };
                fr.readAsDataURL(blob);
              }).catch(function() {
                notify({ translateImageURL: { url: src, target: targetLang } });
              });
            } catch(e) {
              notify({ translateImageURL: { url: src, target: targetLang } });
            }
          }

          function scanVisibleImages() {
            if (!window.__doTranslateActive || !window.__doTranslateImages) return;
            var vh = window.innerHeight || 844;
            var imgs = document.querySelectorAll('img');
            for (var i = 0; i < imgs.length; i++) {
              var img = imgs[i];
              var r = img.getBoundingClientRect();
              if (r.width >= 110 && r.height >= 80 && r.bottom >= -150 && r.top <= vh + 260) {
                requestImageOCR(img);
              }
            }
          }
          window.__doScanVisibleImages = scanVisibleImages;

          if ('IntersectionObserver' in window) {
            window.__doImgObserver = new IntersectionObserver(function(entries) {
              for (var i = 0; i < entries.length; i++) {
                if (entries[i].isIntersecting) requestImageOCR(entries[i].target);
              }
            }, { rootMargin: '180px 0px' });
            var initImgs = document.querySelectorAll('img');
            for (var ii = 0; ii < initImgs.length; ii++) window.__doImgObserver.observe(initImgs[ii]);
          }

          var scrollTimer = null;
          window.__doScrollHandler = function() {
            if (scrollTimer) return;
            scrollTimer = setTimeout(function() {
              scrollTimer = null;
              pruneDetachedOverlays();
              scanVisibleImages();
            }, 90);
          };
          window.addEventListener('scroll', window.__doScrollHandler, { passive: true });
          window.__doResizeHandler = function() { pruneDetachedOverlays(); };
          window.addEventListener('resize', window.__doResizeHandler, { passive: true });

          function rescanForSPARoute() {
            if (!window.__doTranslateActive) return;
            if (location.href !== window.__doLastHref) {
              window.__doLastHref = location.href;
              removeAllOverlays();
            }
            if (document.body) scanRoots([document.body], true);
            scanVisibleImages();
          }
          window.__doOnRouteChange = rescanForSPARoute;
          window.__doPopstateHandler = function() { setTimeout(rescanForSPARoute, 160); };
          window.addEventListener('popstate', window.__doPopstateHandler);

          var mutPending = [];
          var mutTimer = null;
          window.__doMutObserver = new MutationObserver(function(mutations) {
            if (!window.__doTranslateActive || window.__doTranslateSession !== mySession) return;
            for (var mi = 0; mi < mutations.length; mi++) {
              var m = mutations[mi];
              if (m.type === 'childList') {
                for (var ni = 0; ni < m.addedNodes.length; ni++) {
                  var node = m.addedNodes[ni];
                  if (node.nodeType === 1 && node.classList && node.classList.contains('__do-ocr-layer')) continue;
                  mutPending.push(node);
                  if (node.nodeType === 1 && window.__doImgObserver) {
                    if (node.tagName === 'IMG') window.__doImgObserver.observe(node);
                    else if (node.querySelectorAll) {
                      var subImgs = node.querySelectorAll('img');
                      for (var si = 0; si < subImgs.length; si++) window.__doImgObserver.observe(subImgs[si]);
                    }
                  }
                }
              } else if (m.type === 'attributes' && m.target && m.target.tagName === 'IMG') {
                var oldL = window.__doImgLayers.get(m.target);
                if (oldL) { removeOverlayElement(oldL); window.__doImgLayers.delete(m.target); }
                if (window.__doImgObserver) window.__doImgObserver.observe(m.target);
                mutPending.push(m.target);
              }
            }
            if (!mutPending.length || mutTimer) return;
            mutTimer = setTimeout(function() {
              mutTimer = null;
              var batch = mutPending.splice(0, 60);
              if (batch.length) {
                scanRoots(batch, false);
                scanVisibleImages();
              }
            }, 180);
          });
          window.__doMutObserver.observe(document.body || document.documentElement, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['src', 'srcset']
          });

          if (document.body) scanRoots([document.body], true);
          scanVisibleImages();
          return 'started';
        })();
        """#
    }
}
