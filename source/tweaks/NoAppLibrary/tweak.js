// Disable App Library - hides the trailing App Library page and blocks overscroll presentation across iOS 17-27.
function has(obj, sel) {
  try { return !!(obj && obj.respondsToSelector_(sel)); } catch (e) { return false; }
}

const restoredWeak = [];
function guardGone(obj, sel, arg) {
  if (!obj) return;
  const tag = String(obj) + "|" + sel;
  if (restoredWeak.indexOf(tag) >= 0) return;
  restoredWeak.push(tag);
  whenGone(obj, sel, arg);
}

let active = true;
const savedTrailingArrays = [];
const savedTrailingSingle = [];
let savedOverlayController = null;
let haveSavedOverlay = false;

function saveEntry(list, target, value) {
  for (const item of list) {
    if (item.target === target) return;
  }
  list.push({ target, value });
}

function takeEntry(list, target) {
  for (let i = 0; i < list.length; i++) {
    if (list[i].target === target) {
      const v = list[i].value;
      list.splice(i, 1);
      return v;
    }
  }
  return undefined;
}

always("SBIconController", "isAppLibrarySupported", 0);
always("SBIconController", "isAppLibraryAllowed", 0);
always("SBIconController", "libraryViewControllersForIconManager:", 0);
always("SBHIconManager", "isAppLibrarySupported", 0);
always("SBHIconManager", "isAppLibraryAllowed", 0);
always("SBHIconManager", "canPresentOverscrollLibraryForPageTransition", 0);
always("SBRootFolderView", "_trailingCustomPageCount", 0);
always("SBRootFolderView", "_trailingCustomViewShouldBeIndicatedInPageControl", 0);
always("SBRootFolderView", "trailingCustomPageCount", 0);

function applyFlags(obj, on) {
  if (!obj) return;
  const setters = [
    "setAppLibraryAllowed:",
    "setAllowsAppLibrary:",
    "setAppLibraryEnabled:",
    "setLibraryEnabled:",
    "setShowsAppLibrary:"
  ];
  for (const sel of setters) {
    if (!has(obj, sel)) continue;
    try { obj[sel.replace(/:$/, "_")](!on); } catch (e) {}
    guardGone(obj, sel, 1);
  }
}

function applyTrailingTarget(target, on) {
  if (!target) return;
  if (has(target, "setTrailingCustomViewPageHidden:")) {
    try { target.setTrailingCustomViewPageHidden_(!!on); } catch (e) {}
    guardGone(target, "setTrailingCustomViewPageHidden:", 0);
  }
  if (has(target, "setTrailingCustomViewControllers:")) {
    if (on) {
      if (has(target, "trailingCustomViewControllers")) {
        try {
          const prev = target.trailingCustomViewControllers();
          if (prev && prev.length) saveEntry(savedTrailingArrays, target, prev);
        } catch (e) {}
      }
      try { target.setTrailingCustomViewControllers_([]); } catch (e) {}
    } else {
      const prev = takeEntry(savedTrailingArrays, target);
      if (prev) {
        try { target.setTrailingCustomViewControllers_(prev); } catch (e) {}
      }
    }
  }
  if (has(target, "setTrailingCustomViewController:")) {
    if (on) {
      if (has(target, "trailingCustomViewController")) {
        try {
          const prev = target.trailingCustomViewController();
          if (prev) saveEntry(savedTrailingSingle, target, prev);
        } catch (e) {}
      }
      try { target.setTrailingCustomViewController_(null); } catch (e) {}
    } else {
      const prev = takeEntry(savedTrailingSingle, target);
      if (prev) {
        try { target.setTrailingCustomViewController_(prev); } catch (e) {}
      }
    }
  }
}

function apply(on) {
  const icCls = cls("SBIconController");
  if (!icCls || !has(icCls, "sharedInstance")) return;
  const ctrl = icCls.sharedInstance();
  const mgr = has(ctrl, "iconManager") ? ctrl.iconManager() : null;
  const rootFC = has(mgr, "rootFolderController") ? mgr.rootFolderController() : null;
  const rootView = has(rootFC, "rootFolderView") ? rootFC.rootFolderView() : null;
  const cfg = has(mgr, "configuration") ? mgr.configuration() : null;

  if (mgr) {
    if (has(mgr, "setCanPresentOverscrollLibraryForPageTransition:")) {
      try { mgr.setCanPresentOverscrollLibraryForPageTransition_(!on); } catch (e) {}
      guardGone(mgr, "setCanPresentOverscrollLibraryForPageTransition:", 1);
    }
    if (on) {
      if (has(mgr, "setMainDisplayLibraryViewVisible:libraryViewTransitioning:")) {
        try { mgr.setMainDisplayLibraryViewVisible_libraryViewTransitioning_(false, false); } catch (e) {}
      } else {
        if (has(mgr, "setMainDisplayLibraryViewVisible:")) {
          try { mgr.setMainDisplayLibraryViewVisible_(false); } catch (e) {}
        }
        if (has(mgr, "setMainDisplayLibraryViewVisibilityTransitioning:")) {
          try { mgr.setMainDisplayLibraryViewVisibilityTransitioning_(false); } catch (e) {}
        }
      }
      if (has(mgr, "setOverlayLibraryViewController:")) {
        if (!haveSavedOverlay && has(mgr, "overlayLibraryViewController")) {
          try {
            savedOverlayController = mgr.overlayLibraryViewController();
            haveSavedOverlay = !!savedOverlayController;
          } catch (e) {}
        }
        try { mgr.setOverlayLibraryViewController_(null); } catch (e) {}
      }
      if (has(mgr, "_updateOverscrollModalLibraryForScrollToPresented:")) {
        try { mgr._updateOverscrollModalLibraryForScrollToPresented_(false); } catch (e) {}
      }
    } else if (haveSavedOverlay && has(mgr, "setOverlayLibraryViewController:")) {
      try { mgr.setOverlayLibraryViewController_(savedOverlayController); } catch (e) {}
      savedOverlayController = null;
      haveSavedOverlay = false;
    }
  }

  for (const t of [mgr, ctrl, cfg, rootFC, rootView]) applyFlags(t, on);

  const targets = [];
  if (rootFC) targets.push(rootFC);
  if (rootView) targets.push(rootView);
  if (mgr) targets.push(mgr);
  for (const v of views("SBRootFolderView")) {
    if (targets.indexOf(v) < 0) targets.push(v);
  }
  for (const t of targets) applyTrailingTarget(t, on);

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
      if (has(v, "isTrailingCustomViewPageHidden") && !v.isTrailingCustomViewPageHidden()) need = true;
      else if (has(v, "_trailingCustomPageCount") && v._trailingCustomPageCount() > 0) need = true;
    } catch (e) {}
  }
  if (need) apply(true);
});
