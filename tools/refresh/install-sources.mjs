export function sourceInstaller({ gameRunning, waitsForGame, whyOffWork, node, log, fail }) {
  return async function install() {
    if (gameRunning()) {
      waitsForGame("build", "vendor.mjs, route.mjs, plan.mjs and route.mjs --aggregate wait for");
      return false;
    }
    const off = await whyOffWork();
    if (off) {
      log("build", `skipped: ${off}`);
      return false;
    }
    // Invariant: the branch is read again after each command, else a switch during one lets the
    // next run on another branch.
    const isOnWork = async () => !(await whyOffWork());
    const done =
      (await node("vendor", "vendor.mjs")) &&
      (await isOnWork()) &&
      (await node("route", "route.mjs")) &&
      (await isOnWork()) &&
      (await node("plan", "plan.mjs")) &&
      (await isOnWork()) &&
      (await node("aggregate", "route.mjs", "--aggregate")) &&
      (await isOnWork());
    if (!done) {
      log("build", "failed: the installed versions are not recorded, so the next run tries again");
      fail("build");
    }
    return done;
  };
}
