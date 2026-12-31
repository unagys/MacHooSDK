export const PROTOCOL_VERSION: string;
export const MAX_FRAME_BYTES: number;

export type MacHooViewNodeJSON = Record<string, unknown>;

export interface MacHooClientOptions {
  pluginID: string;
  clientName: string;
  clientVersion?: string;
  permissions?: string[];
  socketPath?: string;
}

export interface MacHooWireEnvelope {
  protocolVersion: string;
  requestID: string;
  sentAt: string;
  type: string;
  payload: Record<string, unknown>;
}

export declare const MacHooUI: {
  text(value: string, options?: { style?: string; weight?: string; colorHex?: string; lineLimit?: number }): MacHooViewNodeJSON;
  symbol(name: string, options?: { size?: number; weight?: string; colorHex?: string }): MacHooViewNodeJSON;
  vstack(children: MacHooViewNodeJSON[], options?: { spacing?: number; alignment?: string }): MacHooViewNodeJSON;
  hstack(children: MacHooViewNodeJSON[], options?: { spacing?: number; alignment?: string }): MacHooViewNodeJSON;
  glassCard(child: MacHooViewNodeJSON, options?: { cornerRadius?: number; padding?: number; accentHex?: string }): MacHooViewNodeJSON;
  keyed(id: string, child: MacHooViewNodeJSON): MacHooViewNodeJSON;
  liveTimer(referenceEpochSeconds: number, options?: { style?: string; countingDown?: boolean; fontStyle?: string }): MacHooViewNodeJSON;
  button(id: string, title: string, options?: { symbolName?: string; role?: string; parameters?: Record<string, string> }): MacHooViewNodeJSON;
  copyableCode(text: string, options?: { label?: string; masked?: boolean }): MacHooViewNodeJSON;
};

export declare class MacHooClient {
  readonly pluginID: string;
  readonly clientName: string;
  readonly clientVersion: string;
  readonly permissions: string[];
  readonly socketPath: string;
  constructor(options: MacHooClientOptions);
  connect(): Promise<MacHooWireEnvelope>;
  close(): void;
  send(type: string, payload: Record<string, unknown>): Promise<MacHooWireEnvelope>;
  upsertSurface(args: {
    surfaceID: string;
    kind: string;
    title: string;
    node: MacHooViewNodeJSON;
    cameraCutoutLayout?: string;
  }): Promise<MacHooWireEnvelope>;
  patchSurface(args: {
    surfaceID: string;
    kind: string;
    patches: Array<[string, MacHooViewNodeJSON]>;
  }): Promise<MacHooWireEnvelope>;
}
