import {
  Action,
  ActionPanel,
  closeMainWindow,
  Color,
  Icon,
  List,
  open,
  showToast,
  Toast,
  Keyboard,
} from "@raycast/api";
import { usePromise } from "@raycast/utils";
import {
  getHelperStatus,
  HELPER_APP_PATH,
  openHelperUrl,
  resetHelperPermissions,
  sleep,
  syncPreferencesToConfig,
} from "./lib/helper";

const SCREEN_RECORDING_SETTINGS_URL =
  "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";
const ACCESSIBILITY_SETTINGS_URL =
  "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";

export default function Command() {
  const { data: status, isLoading, revalidate } = usePromise(getHelperStatus);

  const handleTestCapture = async () => {
    syncPreferencesToConfig();
    await closeMainWindow({ clearRootSearch: true });
    await sleep(120);
    await openHelperUrl("snapray://capture");
  };

  const handleRequestPermissions = async () => {
    try {
      await openHelperUrl("snapray://request-permissions");
      await showToast({
        style: Toast.Style.Success,
        title: "Permission Prompt Requested",
        message:
          "Grant access in macOS System Settings, then press ⌘R to refresh.",
      });
      await sleep(800);
      revalidate();
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Failed to Contact Helper",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  };

  const handleQuitHelper = async () => {
    try {
      await openHelperUrl("snapray://quit");
      await showToast({
        style: Toast.Style.Success,
        title: "Background Helper Stopped",
      });
    } catch {
      await showToast({
        style: Toast.Style.Failure,
        title: "Helper Not Running",
      });
    }
  };

  const handleResetStalePermissions = async () => {
    try {
      await resetHelperPermissions();
      await open(SCREEN_RECORDING_SETTINGS_URL);
      await showToast({
        style: Toast.Style.Success,
        title: "Stale Permission Cache Reset",
        message:
          "Re-enable SnapRayHelper in System Settings, then press ⌘R to refresh.",
      });
      await sleep(600);
      revalidate();
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Failed to Reset Permissions",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  };

  return (
    <List isLoading={isLoading} navigationTitle="SnapRay Permissions & Setup">
      <List.Section title="System Status">
        <List.Item
          icon={{
            source: status?.installed ? Icon.CheckCircle : Icon.XMarkCircle,
            tintColor: status?.installed ? Color.Green : Color.Red,
          }}
          title="SnapRayHelper.app"
          subtitle={
            status?.installed
              ? `v${status.version} · ${HELPER_APP_PATH}`
              : "Not installed yet"
          }
          accessories={[
            {
              tag: status?.installed
                ? { value: "Ready", color: Color.Green }
                : { value: "Missing", color: Color.Red },
            },
          ]}
          actions={
            <ActionPanel>
              <Action
                title="Test Capture Region"
                icon={Icon.Camera}
                onAction={handleTestCapture}
              />
              <Action
                title="Refresh Status"
                icon={Icon.ArrowClockwise}
                shortcut={Keyboard.Shortcut.Common.Refresh}
                onAction={revalidate}
              />
              <Action.CopyToClipboard
                title="Copy Helper Path"
                content={HELPER_APP_PATH}
              />
              <Action
                title="Quit Background Helper"
                icon={Icon.Power}
                onAction={handleQuitHelper}
              />
              <Action
                title="Reset Stale Permission Cache & Open Settings"
                icon={Icon.RotateAntiClockwise}
                onAction={handleResetStalePermissions}
              />
            </ActionPanel>
          }
        />

        <List.Item
          icon={{
            source: status?.screenRecording
              ? Icon.CheckCircle
              : Icon.ExclamationMark,
            tintColor: status?.screenRecording ? Color.Green : Color.Orange,
          }}
          title="Screen Recording Permission"
          subtitle="Required for frozen screenshots, window border snap, and MP4 recording"
          accessories={[
            {
              tag: status?.screenRecording
                ? { value: "Granted", color: Color.Green }
                : { value: "Action Needed", color: Color.Orange },
            },
          ]}
          actions={
            <ActionPanel>
              <Action
                title="Open Screen Recording Settings"
                icon={Icon.Gear}
                onAction={() => open(SCREEN_RECORDING_SETTINGS_URL)}
              />
              <Action
                title="Reset Stale Permission Cache & Open Settings"
                icon={Icon.RotateAntiClockwise}
                onAction={handleResetStalePermissions}
              />
              <Action
                title="Request Permissions"
                icon={Icon.Shield}
                onAction={handleRequestPermissions}
              />
              <Action
                title="Refresh Status"
                icon={Icon.ArrowClockwise}
                shortcut={Keyboard.Shortcut.Common.Refresh}
                onAction={revalidate}
              />
            </ActionPanel>
          }
        />

        <List.Item
          icon={{
            source: status?.accessibility ? Icon.CheckCircle : Icon.Info,
            tintColor: status?.accessibility ? Color.Green : Color.Blue,
          }}
          title="Accessibility Permission"
          subtitle="Enables UI control / sub-element border auto-snap inside application windows"
          accessories={[
            {
              tag: status?.accessibility
                ? { value: "Granted", color: Color.Green }
                : { value: "Recommended", color: Color.Blue },
            },
          ]}
          actions={
            <ActionPanel>
              <Action
                title="Open Accessibility Settings"
                icon={Icon.Gear}
                onAction={() => open(ACCESSIBILITY_SETTINGS_URL)}
              />
              <Action
                title="Request Permissions"
                icon={Icon.Shield}
                onAction={handleRequestPermissions}
              />
              <Action
                title="Refresh Status"
                icon={Icon.ArrowClockwise}
                shortcut={Keyboard.Shortcut.Common.Refresh}
                onAction={revalidate}
              />
            </ActionPanel>
          }
        />
      </List.Section>

      <List.Section title="Hotkey & Overlay Shortcuts">
        <List.Item
          icon={Icon.Keyboard}
          title="Bind Global Hotkey in Raycast"
          subtitle="Raycast Settings → Extensions → SnapRay → Capture Region → Record Hotkey (e.g. ⌥⌘A)"
          actions={
            <ActionPanel>
              <Action
                title="Test Capture Region"
                icon={Icon.Camera}
                onAction={handleTestCapture}
              />
            </ActionPanel>
          }
        />
        <List.Item
          icon={Icon.Crop}
          title="Region Auto-Snap & Rounded Corners"
          subtitle="Click snapped element · Drag auto-snaps to UI & visual borders (hold ⌘ to bypass) · Tab/Scroll cycle hierarchy · C toggle macOS rounded corners"
        />
        <List.Item
          icon={Icon.Pencil}
          title="Actions & In-Place Annotation Shortcuts"
          subtitle="E Edit · R Record MP4 · C Rounded Corners · ⌘C / Enter Copy · ⌘S Save · ⇧⌘S Save As · Esc Cancel"
        />
        <List.Item
          icon={Icon.Wand}
          title="Editor Tools (Including Mosaic & Step Size)"
          subtitle="1-8 Tools · M Mosaic/Blur/Solid · V Move · [ / ] or Scroll resize Step Number · ⌘Z / ⇧⌘Z Undo/Redo"
        />
      </List.Section>
    </List>
  );
}
