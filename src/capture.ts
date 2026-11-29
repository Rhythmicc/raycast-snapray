import { closeMainWindow, showToast, Toast } from "@raycast/api";
import {
  isHelperInstalled,
  openHelperUrl,
  sleep,
  syncPreferencesToConfig,
} from "./lib/helper";

export default async function Command() {
  try {
    syncPreferencesToConfig();

    if (!isHelperInstalled()) {
      await showToast({
        style: Toast.Style.Failure,
        title: "SnapRayHelper.app Not Installed",
        message:
          "Run `npm run build:helper` in the extension folder or open Permissions & Setup.",
      });
      return;
    }

    await closeMainWindow({ clearRootSearch: true });
    // Wait briefly for Raycast's window dismissal animation before freezing the display
    await sleep(120);
    await openHelperUrl("snapray://capture");
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Failed to Start Capture",
      message: error instanceof Error ? error.message : String(error),
    });
  }
}
