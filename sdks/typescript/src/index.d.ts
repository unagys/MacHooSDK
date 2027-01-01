export const PROTOCOL_VERSION: string;
export const MAX_FRAME_BYTES: number;

export type MacHooViewNodeJSON = Record<string, unknown>;

export type MacHooFontStyle =
  | "title"
  | "headline"
  | "subheadline"
  | "body"
  | "caption"
  | "monospaced"
  | "monospacedDigit";

export type MacHooFontWeight = "regular" | "medium" | "semibold";

export type MacHooColorTokenName =
  | "primary"
  | "secondary"
  | "tertiary"
  | "accent"
  | "positive"
  | "warning"
  | "destructive"
  | "info";

export type MacHooColorTokenJSON =
  | { readonly primary: Record<string, never> }
  | { readonly secondary: Record<string, never> }
  | { readonly tertiary: Record<string, never> }
  | { readonly accent: Record<string, never> }
  | { readonly positive: Record<string, never> }
  | { readonly warning: Record<string, never> }
  | { readonly destructive: Record<string, never> }
  | { readonly info: Record<string, never> }
  | { readonly custom: { readonly hex: string } };

export type MacHooBindingDomain =
  | "mediaRead"
  | "systemEvents"
  | "activeApp"
  | "weather"
  | "devices"
  | "calendar"
  | "systemStats";

export type MacHooBindingStatus = "loading" | "available" | "empty" | "failed";

export type MacHooTextSource =
  | "musicTitle"
  | "musicArtist"
  | "musicAlbum"
  | "batteryPercentage"
  | "activeAppName"
  | "weatherLocation"
  | "weatherCondition"
  | "temperatureCelsius"
  | "temperatureFahrenheit"
  | "cpuPercentage"
  | "memoryPercentage";

export type MacHooImageSource = "musicArtwork" | "activeAppIcon";

export type MacHooSymbolSource = "playPause" | "battery" | "weather";

export type MacHooProgressSource = "playback" | "battery" | "cpu" | "memory";

export type MacHooListSource = "queue" | "devices" | "calendar";

export type MacHooNativeAction = "playPause" | "nextTrack" | "previousTrack";

export type MacHooNativeToggle = "favorite" | "shuffle";

export type MacHooSimpleConditionName =
  | "playing"
  | "favorite"
  | "shuffled"
  | "charging"
  | "lowPowerMode"
  | "capsLock"
  | "fullScreen";

export type MacHooConditionJSON =
  | { readonly playing: Record<string, never> }
  | { readonly favorite: Record<string, never> }
  | { readonly shuffled: Record<string, never> }
  | { readonly charging: Record<string, never> }
  | { readonly lowPowerMode: Record<string, never> }
  | { readonly capsLock: Record<string, never> }
  | { readonly fullScreen: Record<string, never> }
  | { readonly status: { readonly domain: MacHooBindingDomain; readonly state: MacHooBindingStatus } };

export type MacHooBindingSpecJSON =
  | {
      readonly text: {
        readonly source: MacHooTextSource;
        readonly style: MacHooFontStyle;
        readonly weight: MacHooFontWeight;
        readonly color: MacHooColorTokenJSON;
        readonly lineLimit: number;
      };
    }
  | { readonly image: { readonly source: MacHooImageSource; readonly size: number; readonly cornerRadius: number } }
  | { readonly symbol: { readonly source: MacHooSymbolSource; readonly size: number; readonly color: MacHooColorTokenJSON } }
  | { readonly progress: { readonly source: MacHooProgressSource; readonly color: MacHooColorTokenJSON } }
  | { readonly list: { readonly source: MacHooListSource; readonly limit: number } }
  | { readonly action: { readonly command: MacHooNativeAction; readonly title: string } }
  | { readonly toggle: { readonly control: MacHooNativeToggle; readonly title: string } }
  | { readonly when: { readonly condition: MacHooConditionJSON } }
  | { readonly enabled: { readonly condition: MacHooConditionJSON } }
  | {
      readonly tint: {
        readonly condition: MacHooConditionJSON;
        readonly active: MacHooColorTokenJSON;
        readonly inactive: MacHooColorTokenJSON;
      };
    };

export type MacHooBindingRequirements = {

  readonly domains: MacHooBindingDomain[];
  readonly requiresMediaControl: boolean;

};

export type MacHooPermissionStatus = "undeclared" | "unknown" | "granted" | "denied" | "inactive";

export type MacHooHostEventKind =
  | "permissionsChanged"
  | "capsLockChanged"
  | "screenLockChanged"
  | "displaySleepChanged"
  | "batteryChanged"
  | "notificationRequest"
  | "notificationCode"
  | "outgoingTransfer"
  | "mediaPlayback"
  | "weather"
  | "vpnChanged"
  | "networkChanged"
  | "driveEvent"
  | "overlayChanged"
  | "environmentChanged"
  | "clipboardChanged"
  | "activeAppChanged"
  | "systemStatsChanged"
  | "calendarChanged"
  | "focusChanged"
  | "audioDeviceChanged"
  | "shelfFileDropped"
  | "urlRoute"
  | "mcpToolInvoked"
  | "mediaLyrics"
  | "mediaCommandResult"
  | "launcherQuery"
  | "hotkeyTriggered"
  | "devicesChanged"
  | "extensionIntentInvoked"
  | "extensionIntentResult"
  | "capabilityResponse";

export type MacHooPluginPermission =
  | "notifications"
  | "network"
  | "weather"
  | "files"
  | "clipboard"
  | "calendar"
  | "mediaRead"
  | "drives"
  | "vpn"
  | "sleepAssertion"
  | "haptics"
  | "surfaceOverride"
  | "mediaControl"
  | "shortcuts"
  | "ipc"
  | "systemEvents"
  | "transfer"
  | "overlay"
  | "expandedPanel"
  | "shelfWidget"
  | "menuBarExtra"
  | "lockScreenWidget"
  | "settingsForm"
  | "floatingPopover"
  | "launcher"
  | "actionRing"
  | "mcpTools"
  | "activeApp"
  | "systemStats"
  | "focus"
  | "audioDevice"
  | "urlRoutes"
  | "runShortcuts"
  | "hudToast"
  | "compactWing"
  | "commandCenterTile"
  | "pinnedMiniWidget"
  | "notchDropActions"
  | "secrets"
  | "oauth"
  | "windowControl"
  | "fileDialog"
  | "devices"
  | "aiAssist"
  | "extensionIntents"
  | "mediaLyrics"
  | "audioCue"
  | "openURL";

export type MacHooSurfaceKind =
  | "expandedPanel"
  | "shelfWidget"
  | "menuBarExtra"
  | "lockScreenWidget"
  | "settingsForm"
  | "floatingPopover"
  | "hudToast"
  | "compactWing"
  | "commandCenterTile"
  | "pinnedMiniWidget";

export type MacHooWireErrorCode =
  | "unsupportedVersion"
  | "invalidPayload"
  | "unauthorizedPlugin"
  | "unauthorizedCapability"
  | "rateLimited"
  | "timeout"
  | "notFound"
  | "internalError"
  | "unknown";

export type protocol_version = {

  readonly major: number;
  readonly minor: number;
  readonly patch: number;
  readonly raw: string;

};

export type permission_report = {

  readonly declared: Set<string>;
  readonly granted: Set<string> | null;
  readonly permits_player_handoff: boolean;
  active: boolean;
  status(permission: string): MacHooPermissionStatus;
  apply_wire_update(update: unknown): Set<string>;
  reset(): void;

};

export interface MacHooClientOptions {

  pluginID: string;
  clientName: string;
  clientVersion?: string;
  permissions?: string[];
  socketPath?: string;
  protocolVersion?: string | protocol_version;
  additionalEvents?: MacHooHostEventKind[];
  reportPermissions?: boolean;
  reloadGeneration?: number;
  predecessorGeneration?: number;
  developmentSession?: string;
  onEvent?: (frame: MacHooWireEnvelope) => void;

}

export interface MacHooWireEnvelope {

  protocolVersion: string;
  requestID: string;
  sentAt: string;
  type: string;
  payload: Record<string, unknown>;

}

export type MacHooNodePatchInput =
  | readonly [string, MacHooViewNodeJSON]
  | { readonly targetNodeID: string; readonly replacement: MacHooViewNodeJSON };

export declare const wire_vocabularies: {

  readonly wire_message_types: readonly string[];
  readonly wire_error_codes: readonly MacHooWireErrorCode[];
  readonly plugin_permissions: readonly MacHooPluginPermission[];
  readonly host_event_kinds: readonly MacHooHostEventKind[];
  readonly surface_kinds: readonly MacHooSurfaceKind[];
  readonly camera_cutout_layouts: readonly ("automatic" | "flankCamera" | "belowCamera")[];

};

export declare const binding_vocabularies: {

  readonly color_tokens: readonly MacHooColorTokenName[];
  readonly binding_domains: readonly MacHooBindingDomain[];
  readonly binding_statuses: readonly MacHooBindingStatus[];
  readonly text_sources: readonly MacHooTextSource[];
  readonly image_sources: readonly MacHooImageSource[];
  readonly symbol_sources: readonly MacHooSymbolSource[];
  readonly progress_sources: readonly MacHooProgressSource[];
  readonly list_sources: readonly MacHooListSource[];
  readonly native_actions: readonly MacHooNativeAction[];
  readonly native_toggles: readonly MacHooNativeToggle[];
  readonly simple_conditions: readonly MacHooSimpleConditionName[];

};

export declare const ui_validation_limits: {

  readonly max_depth: number;
  readonly max_nodes: number;
  readonly max_text_length: number;
  readonly max_markdown_length: number;
  readonly max_identifier_length: number;
  readonly max_image_bytes: number;
  readonly max_backdrop_bytes: number;
  readonly max_sparkline_samples: number;
  readonly max_waveform_bars: number;
  readonly max_activity_rings: number;
  readonly max_grid_columns: number;
  readonly max_picker_options: number;
  readonly max_patches_per_batch: number;
  readonly max_lyric_lines: number;
  readonly max_words_per_lyric_line: number;
  readonly max_context_menu_items: number;
  readonly min_numeric_value: number;
  readonly max_numeric_value: number;
  readonly min_numeric_span: number;

};

export declare function parse_protocol_version(raw: string | protocol_version): protocol_version;
export declare function compare_protocol_versions(
  lhs: string | protocol_version,
  rhs: string | protocol_version
): number;
export declare function is_compatible_protocol_version(
  client_version: string | protocol_version,
  host_version?: string | protocol_version
): boolean;
export declare function normalize_wire_error_code(code: unknown): MacHooWireErrorCode;
export declare function normalize_host_event_kind(raw: string): MacHooHostEventKind;
export declare function is_host_event_allowed(
  kind: string,
  granted: ReadonlySet<string> | readonly string[] | null | undefined
): boolean;
export declare function default_additional_events(
  permissions: Iterable<string>,
  options?: { report_permissions?: boolean }
): MacHooHostEventKind[];
export declare function validate_plugin_id(plugin_id: string): void;
export declare function is_valid_semver(version: string): boolean;
export declare function validate_handshake_payload(payload: unknown): void;
export declare function decode_host_event_data(event_payload: unknown): unknown;

export interface WeatherHour {

  readonly date: string;
  readonly temperatureCelsius: number;
  readonly conditionSymbol: string;
  readonly precipitationChancePercent?: number;
  readonly uvIndex?: number;
  readonly windSpeedKilometersPerHour?: number;

}

export interface WeatherDay {

  readonly date: string;
  readonly lowCelsius: number;
  readonly highCelsius: number;
  readonly conditionSymbol: string;
  readonly precipitationChancePercent?: number;
  readonly precipitationMillimeters?: number;
  readonly sunrise?: string;
  readonly sunset?: string;

}

export interface WeatherSky {

  readonly isDaylight?: boolean;
  readonly cloudCoverFraction?: number;
  readonly cloudAltitude?: "low" | "medium" | "high";
  readonly condition?:
    | "clear" | "mostlyClear" | "partlyCloudy" | "mostlyCloudy" | "cloudy" | "fog" | "haze" | "smoke" | "dust"
    | "windy" | "breezy" | "drizzle" | "freezingDrizzle" | "rain" | "heavyRain" | "freezingRain" | "showers"
    | "sleet" | "wintryMix" | "hail" | "flurries" | "snow" | "heavySnow" | "blowingSnow" | "blizzard"
    | "thunderstorms" | "strongStorms" | "tropicalStorm" | "hurricane" | "tornado" | "hot" | "frigid";

}

export interface WeatherDetail {

  readonly feelsLikeCelsius?: number;
  readonly dewPointCelsius?: number;
  readonly humidityPercent?: number;
  readonly uvIndex?: number;
  readonly windSpeedKilometersPerHour?: number;
  readonly windGustKilometersPerHour?: number;
  readonly windDirectionDegrees?: number;
  readonly visibilityMeters?: number;
  readonly pressureHectopascals?: number;
  readonly pressureTrend?: "rising" | "falling" | "steady";
  readonly precipitationLast24HoursMillimeters?: number;
  readonly precipitationNext24HoursMillimeters?: number;
  readonly moonPhase?:
    | "newMoon" | "waxingCrescent" | "firstQuarter" | "waxingGibbous"
    | "fullMoon" | "waningGibbous" | "lastQuarter" | "waningCrescent";
  readonly moonrise?: string;
  readonly moonset?: string;
  readonly averageHighCelsius?: number;

}

/** Up to 24 hours and 10 days. Missing measurements are omitted, percentages use 0–100. */
export interface WeatherForecast {

  readonly hourly: readonly WeatherHour[];
  readonly daily: readonly WeatherDay[];
  readonly timeZoneIdentifier?: string;
  readonly expiresAt?: string;
  readonly highCelsius?: number;
  readonly lowCelsius?: number;
  readonly sunrise?: string;
  readonly sunset?: string;
  readonly sky?: WeatherSky;
  readonly detail?: WeatherDetail;
  readonly airQuality?: { readonly index: number; readonly label?: string };
  readonly attribution?: { readonly providerName: string; readonly legalURL?: string; readonly markURL?: string };

}

/** Current conditions with ISO 8601 timestamps and optional forecast details. */
export interface WeatherSnapshot {

  readonly locationName: string;
  readonly temperatureCelsius: number;
  readonly conditionSymbol: string;
  readonly conditionSummary: string;
  readonly updatedAt: string;
  readonly forecast: WeatherForecast | null;

}

/** Read details before expiry, or indefinitely if the host did not supply an expiry. */
export declare function fresh_weather_forecast(sample: WeatherSnapshot | null, at?: Date): WeatherForecast | null;

/**
 * Apply each host.event payload in order from onEvent. Declare weather and enable reportPermissions
 * for revocations. Unrelated events preserve current. Null, malformed readings and denial clear it.
 * Reset current on disconnect. Malformed details only clear the forecast.
 */
export declare function decode_weather_event(
  client: Pick<MacHooClient, "pluginID" | "permissionStatus">,
  event_payload: unknown,
  current?: WeatherSnapshot | null
): WeatherSnapshot | null;

export declare function create_permission_report(
  declared_permissions: Iterable<string>,
  options?: { active?: boolean }
): permission_report;
export declare function validate_hex_color(value: string): void;
export declare function validate_identifier(value: string, field: string): void;
export declare function validate_node(
  node: unknown,
  options?: { protocolVersion?: string | protocol_version }
): MacHooBindingRequirements;
export declare function validated_binding_requirements(
  node: unknown,
  options?: { protocolVersion?: string | protocol_version }
): MacHooBindingRequirements;
export declare function apply_patches(
  node: MacHooViewNodeJSON,
  patches: readonly MacHooNodePatchInput[],
  options?: { protocolVersion?: string | protocol_version }
): MacHooViewNodeJSON;

export declare const MacHooUI: {

  text(value: string, options?: { style?: string; weight?: string; colorHex?: string; lineLimit?: number }): MacHooViewNodeJSON;
  symbol(name: string, options?: { size?: number; weight?: string; colorHex?: string }): MacHooViewNodeJSON;
  vstack(children: MacHooViewNodeJSON[], options?: { spacing?: number; alignment?: string }): MacHooViewNodeJSON;
  hstack(children: MacHooViewNodeJSON[], options?: { spacing?: number; alignment?: string }): MacHooViewNodeJSON;
  glassCard(child: MacHooViewNodeJSON, options?: { cornerRadius?: number; padding?: number; accentHex?: string }): MacHooViewNodeJSON;
  divider(): MacHooViewNodeJSON;
  spacer(minLength?: number): MacHooViewNodeJSON;
  keyed(id: string, child: MacHooViewNodeJSON): MacHooViewNodeJSON;
  liveTimer(referenceEpochSeconds: number, options?: { style?: string; countingDown?: boolean; fontStyle?: string }): MacHooViewNodeJSON;
  button(id: string, title: string, options?: { symbolName?: string; role?: string; parameters?: Record<string, string> }): MacHooViewNodeJSON;
  copyableCode(text: string, options?: { label?: string; masked?: boolean }): MacHooViewNodeJSON;
  styled(child: MacHooViewNodeJSON, options?: { minWidth?: number; maxWidth?: number; minHeight?: number; maxHeight?: number; opacity?: number; cornerRadius?: number; clipped?: boolean }): MacHooViewNodeJSON;
  hoverOverlay(content: MacHooViewNodeJSON, overlay: MacHooViewNodeJSON, options?: { scrimOpacity?: number; transition?: string }): MacHooViewNodeJSON;
  presentation(
    child: MacHooViewNodeJSON,
    style: {
      fillWidth?: boolean;
      fillHeight?: boolean;
      liquidGlass?: boolean;
      replaceSymbols?: boolean;
      compactProgress?: boolean;
      liveSpectrum?: boolean;
      lyricLines?: 1 | 2;
      lyricSeekActionID?: string;
      swipeLeftActionID?: string;
      swipeRightActionID?: string;
      backdropData?: string;
      dialog?: "popover" | "alert";
    },
    detail?: MacHooViewNodeJSON
  ): MacHooViewNodeJSON;
  timedLyrics(
    lines: Record<string, unknown>[],
    clockAnchorEpoch: number,
    elapsedAtAnchor: number,
    options?: { playbackRate?: number; isPlaying?: boolean; showRomanization?: boolean }
  ): MacHooViewNodeJSON;
  mediaArtwork(options?: { base64Data?: string; motionReference?: string; size?: number; cornerRadius?: number }): MacHooViewNodeJSON;
  mediaProgress(clockAnchorEpoch: number, elapsedAtAnchor: number, duration: number, options?: { playbackRate?: number; isPlaying?: boolean; seekActionID?: string }): MacHooViewNodeJSON;
  link(title: string, url: string, options?: { symbolName?: string }): MacHooViewNodeJSON;
  colorToken(token: MacHooColorTokenName | MacHooColorTokenJSON): MacHooColorTokenJSON;
  customColor(hex: string): { readonly custom: { readonly hex: string } };
  condition(cond: MacHooSimpleConditionName | MacHooConditionJSON): MacHooConditionJSON;
  statusCondition(
    domain: MacHooBindingDomain,
    state: MacHooBindingStatus
  ): { readonly status: { readonly domain: MacHooBindingDomain; readonly state: MacHooBindingStatus } };
  binding(
    spec: MacHooBindingSpecJSON,
    options?: { content?: MacHooViewNodeJSON; alternate?: MacHooViewNodeJSON }
  ): MacHooViewNodeJSON;
  boundText(
    source: MacHooTextSource,
    options?: {
      style?: MacHooFontStyle;
      weight?: MacHooFontWeight;
      color?: MacHooColorTokenName | MacHooColorTokenJSON;
      lineLimit?: number;
    }
  ): MacHooViewNodeJSON;
  boundImage(source: MacHooImageSource, options?: { size?: number; cornerRadius?: number }): MacHooViewNodeJSON;
  boundSymbol(
    source: MacHooSymbolSource,
    options?: { size?: number; color?: MacHooColorTokenName | MacHooColorTokenJSON }
  ): MacHooViewNodeJSON;
  boundProgress(
    source: MacHooProgressSource,
    options?: { color?: MacHooColorTokenName | MacHooColorTokenJSON }
  ): MacHooViewNodeJSON;
  boundList(source: MacHooListSource, options?: { limit?: number }): MacHooViewNodeJSON;
  boundAction(command: MacHooNativeAction, title: string): MacHooViewNodeJSON;
  boundToggle(control: MacHooNativeToggle, title: string): MacHooViewNodeJSON;
  boundWhen(
    cond: MacHooSimpleConditionName | MacHooConditionJSON,
    content: MacHooViewNodeJSON | MacHooViewNodeJSON[],
    options?: { alternate?: MacHooViewNodeJSON }
  ): MacHooViewNodeJSON;
  boundEnabled(
    cond: MacHooSimpleConditionName | MacHooConditionJSON,
    content: MacHooViewNodeJSON
  ): MacHooViewNodeJSON;
  boundTint(
    cond: MacHooSimpleConditionName | MacHooConditionJSON,
    content: MacHooViewNodeJSON,
    options: {
      active: MacHooColorTokenName | MacHooColorTokenJSON;
      inactive?: MacHooColorTokenName | MacHooColorTokenJSON;
    }
  ): MacHooViewNodeJSON;
  validateNode(node: unknown, options?: { protocolVersion?: string | protocol_version }): MacHooBindingRequirements;
  validatedBindingRequirements(
    node: unknown,
    options?: { protocolVersion?: string | protocol_version }
  ): MacHooBindingRequirements;
  applyPatches(
    node: MacHooViewNodeJSON,
    patches: readonly MacHooNodePatchInput[],
    options?: { protocolVersion?: string | protocol_version }
  ): MacHooViewNodeJSON;

};

export declare class MacHooClient {

  readonly pluginID: string;
  readonly clientName: string;
  readonly clientVersion: string;
  readonly permissions: string[];
  readonly protocolVersion: string;
  readonly socketPath: string;
  readonly grantedPermissions: Set<string> | null;
  readonly permitsPlayerHandoff: boolean;
  constructor(options: MacHooClientOptions);
  permissionStatus(permission: string): MacHooPermissionStatus;
  drainEvents(): MacHooWireEnvelope[];
  connect(): Promise<MacHooWireEnvelope>;
  close(): void;
  send(type: string, payload: Record<string, unknown>): Promise<MacHooWireEnvelope>;
  upsertSurface(args: {
    surfaceID: string;
    kind: string;
    title: string;
    node: MacHooViewNodeJSON;
    cameraCutoutLayout?: string;
    subtitle?: string;
    symbolName?: string;
    badgeText?: string;
    preferredWidth?: number;
    preferredHeight?: number;
    acceptsFileDrops?: boolean;
    acceptedFileTypes?: string[];
    metadata?: Record<string, string>;
    floatingPolicy?: Record<string, unknown>;
    handoffPolicy?: { domain: string; preserveAuxiliaryHostSurfaces: boolean };
    validate?: boolean;
  }): Promise<MacHooWireEnvelope>;
  patchSurface(args: {
    surfaceID: string;
    kind: string;
    patches: Array<[string, MacHooViewNodeJSON]>;
    validate?: boolean;
  }): Promise<MacHooWireEnvelope>;
  dismissSurface(args?: { surfaceID?: string; kind?: string }): Promise<MacHooWireEnvelope>;
  capabilityRequest(capabilityAction: string, args?: Record<string, string>): Promise<MacHooWireEnvelope>;

}
