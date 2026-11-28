import { Workspace } from 'liborg_tasks_harmony.so'

export interface HttpServerInfo { readonly address: string; }
export interface HttpUiRequest { path: string; method: string; body: string; }
export interface HttpUiResponse { status: number; body: string; }
export type HttpUiHandler = (request: HttpUiRequest, respond: (response: HttpUiResponse) => void) => void;

export declare class HttpWorkspace extends Workspace {
  startHttpServer(port?: number, handler?: HttpUiHandler): Promise<HttpServerInfo>;
  stopHttpServer(): Promise<void>;
  httpServerStatus(): Promise<HttpServerInfo | null>;
}
