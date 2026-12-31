// Disable Today View - hides the leading Widgets page and blocks autoscroll/presentation across iOS 17-27.
function has(obj, sel) {
  try { return !!(obj && obj.respondsToSelector_(sel)); } catch (e) { return false; }
}

const guardedTargets = [];
const guardedSels = [];
function guardGone(obj, sel, arg) {
  if (!obj) return;
  let idx = guardedTargets.indexOf(obj);
  if (idx < 0) {
    idx = guardedTargets.length;
    guardedTargets.push(obj);
    guardedSels.push([]);
  }
  if (guardedSels[idx].indexOf(sel) >= 0) return;
  guardedSels[idx].push(sel);
  whenGone(obj, sel, arg);
}

let active = true;

always("SBRootFolderView", "leadingCustomPageCount", 0);
always("SBRootFolderView", "allowsAutoscrollToLeadingCustomView", 0);
always("SBHIconManager", "presentTodayOverlay", 0);
always("SBHIconManager", "presentTodayOverlayForIconDragManager:", 0);
always("SBIconController", "activateTodayViewWithCompletion:", 0);

function applyTarget(target, on) {
  if (!target) return;
  if (has(target, "setLeadingCustomViewPageHidden:")) {
    try { target.setLeadingCustomViewPageHidden_(!!on); } catch (e) {}
    guardGone(target, "setLeadingCustomViewPageHidden:", 0);
  }
  if (has(target, "setTodayViewPageHidden:")) {
    try { target.setTodayViewPageHidden_(!!on); } catch (e) {}
    guardGone(target, "setTodayViewPageHidden:", 0);
  }
  if (has(target, "setAllowsAutoscrollToLeadingCustomView:")) {
    try { target.setAllowsAutoscrollToLeadingCustomView_(!on); } catch (e) {}
    guardGone(target, "setAllowsAutoscrollToLeadingCustomView:", 1);
  }
}

function apply(on) {
  log("apply", on);
  const icCls = cls("SBIconController");
  if (!icCls || !has(icCls, "sharedInstance")) return;
  const ctrl = icCls.sharedInstance();
  const mgr = has(ctrl, "iconManager") ? ctrl.iconManager() : null;
  const rootFC = has(mgr, "rootFolderController") ? mgr.rootFolderController() : null;
  const rootView = has(rootFC, "rootFolderView") ? rootFC.rootFolderView() : null;

  const targets = [];
  if (rootFC) targets.push(rootFC);
  if (rootView) targets.push(rootView);
  for (const v of views("SBRootFolderView")) {
    if (targets.indexOf(v) < 0) targets.push(v);
  }
  for (const t of targets) applyTarget(t, on);

  if (rootView && has(rootView, "_updatePageControlNumberOfPages")) {
    try { rootView._updatePageControlNumberOfPages(); } catch (e) {}
  }
  for (const v of views("SBRootFolderView")) {
    if (v !== rootView && has(v, "_updatePageControlNumberOfPages")) {
      try { v._updatePageControlNumberOfPages(); } catch (e) {}
    }
  }
  if (mgr) {
    if (has(mgr, "setNeedsRelayout:")) {
      try { mgr.setNeedsRelayout_(true); } catch (e) {}
    }
    if (has(mgr, "layoutIconListsWithAnimationType:forceRelayout:")) {
      try { mgr.layoutIconListsWithAnimationType_forceRelayout_(0, true); } catch (e) {}
    } else if (has(mgr, "relayout")) {
      try { mgr.relayout(); } catch (e) {}
    }
  }
  if (rootView && has(rootView, "setNeedsLayout")) {
    try { rootView.setNeedsLayout(); } catch (e) {}
  }
  if (rootFC && has(rootFC, "view")) {
    try {
      const fcView = rootFC.view();
      if (has(fcView, "setNeedsLayout")) fcView.setNeedsLayout();
    } catch (e) {}
  }
}

apply(true);
onSwitch(state => { active = state; apply(state); });
every(5, () => {
  if (!active) return;
  let need = false;
  for (const v of views("SBRootFolderView")) {
    try {
      if (has(v, "isLeadingCustomViewPageHidden") && !v.isLeadingCustomViewPageHidden()) need = true;
      else if (has(v, "allowsAutoscrollToLeadingCustomView") && v.allowsAutoscrollToLeadingCustomView()) need = true;
    } catch (e) {}
  }
  if (need) apply(true);
});
