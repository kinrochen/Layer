/**
 * Layer 离线插件 API v1 的开发期约定。适用于 Layer 1.4.0。
 * 类型文件放在插件包外，仅供编辑器使用。
 */
export as namespace LayerV1
export type Value = string | number | boolean | null | Value[] | { [key: string]: Value }
export type RecordValue = { [key: string]: Value }

export type Snapshot = {
  readonly revision: number
  readonly settings: Readonly<RecordValue>
  readonly data: Readonly<RecordValue>
}

export type SaveRequest = {
  baseRevision: number
  settings: Readonly<RecordValue>
  data: Readonly<RecordValue>
}

export type SaveError =
  | { code: "CONFLICT"; current: Snapshot }
  | { code: "INVALID" | "TOO_LARGE" | "CLOSED" | "IO_ERROR" }

export interface Context {
  readonly root: HTMLElement
  readonly snapshot: Snapshot
  readonly signal: AbortSignal
  /** 全量原子提交，仅对当前实例有效。失败时拒绝并返回 SaveError。 */
  save(request: SaveRequest): Promise<Snapshot>
}

export interface LayerPlugin {
  /** 每个展示位置在独立的模块环境中挂载。 */
  mount(ctx: Context): void
  /** 同一实例的其他位置已提交新状态。 */
  update(snapshot: Snapshot): void
  /** signal 已触发。只清理资源，不能依靠此时写盘。 */
  unmount(): void
}
