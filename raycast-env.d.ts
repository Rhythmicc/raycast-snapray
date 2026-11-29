/// <reference types="@raycast/api">

/* 🚧 🚧 🚧
 * This file is auto-generated from the extension's manifest.
 * Do not modify manually. Instead, update the `package.json` file.
 * 🚧 🚧 🚧 */

/* eslint-disable @typescript-eslint/ban-types */

type ExtensionPreferences = {
  /** Save Directory - Folder where screenshots and MP4 recordings are saved */
  "saveDirectory": string,
  /** Image Format - Default file format when saving screenshots */
  "imageFormat": "png" | "jpeg",
  /** Recording Frame Rate - Target frame rate for MP4 screen recordings */
  "recordingFps": "30" | "60",
  /** UI Element Auto-Snap - When enabled and Accessibility permission is granted, hovering and manual dragging snap to UI controls inside windows */
  "enableElementSnap": boolean,
  /** Auto Rounded Corners - Clips window and full-screen captures with native macOS continuous squircle rounded corners and transparent PNG background */
  "autoRoundedCorners": boolean,
  /** Reveal After Save - Automatically open Finder selecting the saved screenshot or recording */
  "revealInFinderAfterSave": boolean,
  /** Copy Path After Record - Automatically copy the saved MP4 path to clipboard when recording stops */
  "copyPathAfterRecord": boolean
}

/** Preferences accessible in all the extension's commands */
declare type Preferences = ExtensionPreferences

declare namespace Preferences {
  /** Preferences accessible in the `capture` command */
  export type Capture = ExtensionPreferences & {}
  /** Preferences accessible in the `history` command */
  export type History = ExtensionPreferences & {}
  /** Preferences accessible in the `setup` command */
  export type Setup = ExtensionPreferences & {}
}

declare namespace Arguments {
  /** Arguments passed to the `capture` command */
  export type Capture = {}
  /** Arguments passed to the `history` command */
  export type History = {}
  /** Arguments passed to the `setup` command */
  export type Setup = {}
}

