import {
  Action,
  ActionPanel,
  Alert,
  Clipboard,
  closeMainWindow,
  confirmAlert,
  Grid,
  Icon,
  showHUD,
  showInFinder,
  showToast,
  Toast,
  Keyboard,
} from "@raycast/api";
import fs from "fs";
import path from "path";
import { useCallback, useState } from "react";
import {
  clearHistory,
  formatDuration,
  formatTimestamp,
  HistoryItem,
  loadHistory,
  openHelperUrl,
  removeHistoryItem,
  sleep,
  syncPreferencesToConfig,
} from "./lib/helper";

type FilterKind = "all" | "image" | "video";

export default function Command() {
  const [filter, setFilter] = useState<FilterKind>("all");
  const [items, setItems] = useState<HistoryItem[]>(() => loadHistory());

  const reload = useCallback(() => {
    setItems(loadHistory());
  }, []);

  const filteredItems = items.filter((item) => {
    if (filter === "all") return true;
    return item.type === filter;
  });

  const handleStartNewCapture = async () => {
    syncPreferencesToConfig();
    await closeMainWindow({ clearRootSearch: true });
    await sleep(120);
    await openHelperUrl("snapray://capture");
  };

  const handleReEdit = async (item: HistoryItem) => {
    syncPreferencesToConfig();
    await closeMainWindow({ clearRootSearch: true });
    await sleep(100);
    await openHelperUrl(
      `snapray://edit?path=${encodeURIComponent(item.filePath)}`,
    );
  };

  const handleCopyFile = async (item: HistoryItem) => {
    await Clipboard.copy({ file: item.filePath });
    await showHUD(
      item.type === "image"
        ? "Copied screenshot to clipboard"
        : "Copied video file to clipboard",
    );
  };

  const handleDeleteEntry = async (item: HistoryItem) => {
    const next = removeHistoryItem(item.id);
    setItems(next);
    await showToast({
      style: Toast.Style.Success,
      title: "Removed from History",
    });
  };

  const handleClearAll = async () => {
    const confirmed = await confirmAlert({
      title: "Clear Capture History?",
      message:
        "This clears the history list in Raycast. Saved files in your save folder will not be deleted.",
      primaryAction: {
        title: "Clear History",
        style: Alert.ActionStyle.Destructive,
      },
    });
    if (confirmed) {
      clearHistory();
      setItems([]);
      await showToast({ style: Toast.Style.Success, title: "History Cleared" });
    }
  };

  return (
    <Grid
      columns={4}
      aspectRatio="16/9"
      fit={Grid.Fit.Contain}
      searchBarPlaceholder="Search captures by filename or date..."
      searchBarAccessory={
        <Grid.Dropdown
          tooltip="Filter Captures"
          value={filter}
          onChange={(val) => setFilter(val as FilterKind)}
        >
          <Grid.Dropdown.Item
            title="All Captures"
            value="all"
            icon={Icon.AppWindowGrid3x3}
          />
          <Grid.Dropdown.Item
            title="Screenshots"
            value="image"
            icon={Icon.Image}
          />
          <Grid.Dropdown.Item
            title="Recordings (MP4)"
            value="video"
            icon={Icon.Video}
          />
        </Grid.Dropdown>
      }
    >
      {filteredItems.length === 0 ? (
        <Grid.EmptyView
          icon={Icon.Camera}
          title="No Captures Yet"
          description="Trigger Capture Region to take a screenshot, annotate/mosaic, or record an MP4."
          actions={
            <ActionPanel>
              <Action
                title="Capture Region"
                icon={Icon.Camera}
                onAction={handleStartNewCapture}
              />
              <Action
                title="Refresh History"
                icon={Icon.ArrowClockwise}
                onAction={reload}
              />
            </ActionPanel>
          }
        />
      ) : (
        filteredItems.map((item) => {
          const filename = path.basename(item.filePath);
          const previewPath =
            item.thumbnailPath && fs.existsSync(item.thumbnailPath)
              ? item.thumbnailPath
              : item.type === "image"
                ? item.filePath
                : undefined;

          const subtitleParts = [`${item.width}×${item.height}`];
          if (item.type === "video" && item.durationSeconds) {
            subtitleParts.push(formatDuration(item.durationSeconds));
          }
          subtitleParts.push(formatTimestamp(item.createdAt));

          return (
            <Grid.Item
              key={item.id}
              content={
                previewPath ? { source: previewPath } : { source: Icon.Video }
              }
              title={filename}
              subtitle={subtitleParts.join(" · ")}
              keywords={[
                filename,
                item.type,
                item.action,
                formatTimestamp(item.createdAt),
              ]}
              actions={
                <ActionPanel>
                  <ActionPanel.Section>
                    {item.type === "image" ? (
                      <>
                        <Action
                          title="Copy Image"
                          icon={Icon.Clipboard}
                          onAction={() => handleCopyFile(item)}
                        />
                        <Action
                          title="Annotate & Mosaic"
                          icon={Icon.Pencil}
                          shortcut={Keyboard.Shortcut.Common.Edit}
                          onAction={() => handleReEdit(item)}
                        />
                      </>
                    ) : (
                      <>
                        <Action.Open
                          title="Open Video"
                          target={item.filePath}
                          icon={Icon.Play}
                        />
                        <Action
                          title="Copy Video File"
                          icon={Icon.Clipboard}
                          onAction={() => handleCopyFile(item)}
                        />
                      </>
                    )}
                    <Action
                      title="Show in Finder"
                      icon={Icon.Finder}
                      shortcut={{ modifiers: ["cmd", "shift"], key: "f" }}
                      onAction={() => showInFinder(item.filePath)}
                    />
                    <Action.CopyToClipboard
                      title="Copy File Path"
                      content={item.filePath}
                      shortcut={Keyboard.Shortcut.Common.Copy}
                    />
                  </ActionPanel.Section>

                  <ActionPanel.Section>
                    <Action
                      title="New Capture"
                      icon={Icon.Camera}
                      shortcut={Keyboard.Shortcut.Common.New}
                      onAction={handleStartNewCapture}
                    />
                    <Action
                      title="Refresh History"
                      icon={Icon.ArrowClockwise}
                      shortcut={Keyboard.Shortcut.Common.Refresh}
                      onAction={reload}
                    />
                    <Action
                      title="Remove from History"
                      icon={Icon.Trash}
                      style={Action.Style.Destructive}
                      shortcut={{ modifiers: ["ctrl"], key: "x" }}
                      onAction={() => handleDeleteEntry(item)}
                    />
                    <Action
                      title="Clear All History"
                      icon={Icon.Trash}
                      style={Action.Style.Destructive}
                      onAction={handleClearAll}
                    />
                  </ActionPanel.Section>
                </ActionPanel>
              }
            />
          );
        })
      )}
    </Grid>
  );
}
