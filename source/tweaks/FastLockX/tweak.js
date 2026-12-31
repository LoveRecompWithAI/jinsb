// FastLockX - native in-SpringBoard unlock observer/timer via FastLockX.m.
let active = true;
function sync() {
  if (typeof __flxApply !== "function") return;
  const pulse = !!pref("pulse");
  const retry = Number(pref("retry")) || 0.3;
  __flxApply(active, pulse, retry);
}
sync();
onPrefs(() => { if (active) sync(); });
onSwitch(state => { active = state; sync(); });
