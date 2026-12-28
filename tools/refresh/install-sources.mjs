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
    const done =
      (await node("vendor", "vendor.mjs")) &&
      (await node("route", "route.mjs")) &&
      (await node("plan", "plan.mjs")) &&
      (await node("aggregate", "route.mjs", "--aggregate")) &&
      !(await whyOffWork());
    if (!done) {
      log("build", "failed: the installed versions are not recorded, so the next run tries again");
      fail("build");
    }
    return done;
  };
}
