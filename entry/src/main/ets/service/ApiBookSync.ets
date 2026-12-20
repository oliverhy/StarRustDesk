import { ApiBook, ApiPeer, ApiFailure, RustDeskApiService } from './RustDeskApiService';
import { ApiAddressBookImport } from './ApiAddressBookImport';
import { RustDeskNapi } from './RustDeskNapi';
import { OperationDiagnostic } from './OperationDiagnostic';
import { SavedConnectionEditing } from '../model/SavedConnectionEditing';

export interface BookSyncChange { id: string; name: string; kind: string; local?: ApiPeer; remote?: ApiPeer; }
export interface BookSyncPlan {
  key: string; revision: number; rows: string; baseline: string; includeDirect: boolean;
  remote: ApiPeer[]; changes: BookSyncChange[]; skipped: string[];
}

export class ApiBookSync {
  static same(a?: ApiPeer, b?: ApiPeer): boolean {
    if (!a || !b) return a === b;
    return a.name === b.name && JSON.stringify(a.tags.slice().sort()) === JSON.stringify(b.tags.slice().sort());
  }
  static diff(base: ApiPeer[], local: ApiPeer[], remote: ApiPeer[]): BookSyncChange[] {
    const ids = Array.from(new Set(base.concat(local, remote).map((p: ApiPeer) => p.id)));
    const result: BookSyncChange[] = [];
    for (const id of ids) {
      const b = base.find((p: ApiPeer) => p.id === id);
      const l = local.find((p: ApiPeer) => p.id === id);
      const r = remote.find((p: ApiPeer) => p.id === id);
      if (ApiBookSync.same(l, r)) continue;
      const lc = !ApiBookSync.same(l, b), rc = !ApiBookSync.same(r, b);
      const kind = lc && rc ? 'conflict' : lc ? (l ? 'upload' : 'deleteRemote') : (r ? 'download' : 'deleteLocal');
      result.push({ id: id, name: l?.name || r?.name || b?.name || id, kind: kind, local: l, remote: r });
    }
    return result;
  }
  // Use exactly the same opt-in policy for local, remote and baseline rows.
  static syncableId(id: string, includeDirect: boolean = false): boolean {
    return RustDeskApiService.validPeerId(id) && (includeDirect || !SavedConnectionEditing.addressEntry(id));
  }
  private static scope(): string {
    return SavedConnectionEditing.network(RustDeskNapi.getOption('custom-rendezvous-server'), RustDeskNapi.getOption('key'));
  }

  static key(api: RustDeskApiService, book: ApiBook): string {
    // Earlier checkpoints included unconfirmed/unsaved devices. They cannot
    // serve as evidence of a local deletion, even after a network switch.
    return 'api-book-v3:' + SavedConnectionEditing.scopeDigest(JSON.stringify([ApiBookSync.scope(), api.server,
      api.username, book.guid || 'legacy']));
  }
  static readLocal(): Record<string, string>[] {
    const rows = JSON.parse(RustDeskNapi.getOption('saved-connections') || '[]') as Record<string, string>[];
    if (!Array.isArray(rows) || rows.some((p: Record<string, string>) => !p || typeof p.remoteId !== 'string')) throw new ApiFailure('本地连接格式错误');
    return rows;
  }

  private static identity(id: string): string {
    return id.includes(':') ? id.toLowerCase() : id;
  }

  private static checkPlan(api: RustDeskApiService, book: ApiBook, plan: BookSyncPlan): void {
    if (plan.key !== ApiBookSync.key(api, book) || plan.revision !== api.sessionRevision() ||
      plan.rows !== RustDeskNapi.getOption('saved-connections') || plan.baseline !== RustDeskNapi.getOption(plan.key)) {
      throw new ApiFailure('账号或本地数据已变化，请重新预览');
    }
  }
  static async preview(api: RustDeskApiService, book: ApiBook, includeDirect: boolean = false): Promise<BookSyncPlan> {
    const trace = new OperationDiagnostic('api-book-sync', 'preview');
    try {
    trace.event('read_local', { legacy: book.legacy });
    const key = ApiBookSync.key(api, book);
    const revision = api.sessionRevision();
    const rows = RustDeskNapi.getOption('saved-connections');
    const baseline = RustDeskNapi.getOption(key);
    const base = JSON.parse(baseline || '[]') as ApiPeer[];
    if (!Array.isArray(base) || base.some((p: ApiPeer) => !p || typeof p.id !== 'string' ||
      typeof p.name !== 'string' || !Array.isArray(p.tags))) throw new ApiFailure('同步基线格式错误，已停止，未改动数据');
    trace.event('read_remote');
    const remote = (await api.peers(book, true)).filter((p: ApiPeer) => ApiBookSync.syncableId(p.id, includeDirect));
    if (key !== ApiBookSync.key(api, book) || revision !== api.sessionRevision() ||
      baseline !== RustDeskNapi.getOption(key) || rows !== RustDeskNapi.getOption('saved-connections')) {
      throw new ApiFailure('账号或本地连接已改变，请重试');
    }
    const scope = ApiBookSync.scope();
    const all = ApiBookSync.readLocal();
    const eligible = all.filter((p: Record<string, string>) => p.serverScope === scope && ApiBookSync.syncableId(p.remoteId, includeDirect));
    const skipped = new Set<string>();
    const seen = new Set<string>();
    const spelling = new Map<string, string>();
    for (const row of all) {
      const id = SavedConnectionEditing.endpoint(row.remoteId);
      if (!ApiBookSync.syncableId(id, includeDirect)) continue;
      const identity = ApiBookSync.identity(id);
      if (SavedConnectionEditing.legacyScope(row.serverScope) || id !== row.remoteId ||
        (row.serverScope !== scope && SavedConnectionEditing.validScope(row.serverScope) === 'network-invalid')) {
        skipped.add(identity);
      }
      if (row.serverScope !== scope) continue;
      if (seen.has(identity)) skipped.add(identity);
      seen.add(identity);
      spelling.set(identity, id);
    }
    const prior = base.filter((p: ApiPeer) => ApiBookSync.syncableId(p.id, includeDirect));
    for (const peer of prior.concat(remote)) {
      const identity = ApiBookSync.identity(peer.id);
      if (spelling.has(identity) && spelling.get(identity) !== peer.id) skipped.add(identity);
      spelling.set(identity, peer.id);
    }
    const local = eligible
      .map((p: Record<string, string>) => {
        const old = base.find((v: ApiPeer) => v.id === p.remoteId);
        return { id: p.remoteId, name: p.name || p.remoteId, platform: old?.platform || '', tags: old?.tags || [] } as ApiPeer;
      });
    const changes = ApiBookSync.diff(prior, local, remote).filter((c: BookSyncChange) =>
      !skipped.has(ApiBookSync.identity(c.id)));
    trace.end('completed', { items: local.length, remote_items: remote.length,
      conflicts: changes.filter((c: BookSyncChange) => c.kind === 'conflict').length,
      deletions: changes.filter((c: BookSyncChange) => c.kind === 'deleteLocal' || c.kind === 'deleteRemote').length });
    return { key: key, revision: revision, rows: rows, baseline: baseline, includeDirect: includeDirect,
      remote: remote, changes: changes, skipped: Array.from(skipped) };
    } catch (error) { trace.fail(error as Object); throw error as Error; }
  }
  static async apply(api: RustDeskApiService, book: ApiBook, plan: BookSyncPlan, preferLocal: boolean): Promise<void> {
    const trace = new OperationDiagnostic('api-book-sync', 'apply');
    let writes = 0;
    try {
    trace.event('preflight', { items: plan.changes.length, prefer_local: preferLocal, legacy: book.legacy });
    ApiBookSync.checkPlan(api, book, plan);
    const skipped = new Set<string>(plan.skipped);
    if (plan.changes.some((c: BookSyncChange) => !ApiBookSync.syncableId(c.id, plan.includeDirect) ||
      skipped.has(ApiBookSync.identity(c.id)))) throw new ApiFailure('账号或本地数据已变化，请重新预览');
    trace.event('read_remote');
    const current = (await api.peers(book, true)).filter((p: ApiPeer) => ApiBookSync.syncableId(p.id, plan.includeDirect));
    ApiBookSync.checkPlan(api, book, plan);
    if (JSON.stringify(current) !== JSON.stringify(plan.remote)) throw new ApiFailure('服务器数据已变化，请重新预览');
    // Preflight permissions before any operation. A read-only book can still be imported.
    const push = plan.changes.some((c: BookSyncChange) => c.kind === 'upload' || c.kind === 'deleteRemote' || (c.kind === 'conflict' && preferLocal));
    trace.event('permissions');
    if (push && !book.writable) throw new ApiFailure('地址簿只读，请使用导入功能');
    const pull: ApiPeer[] = [], remove: string[] = [];
    let expected = plan.remote.slice();
    trace.event('write_remote');
    for (const change of plan.changes) {
      ApiBookSync.checkPlan(api, book, plan);
      const useLocal = change.kind === 'upload' || change.kind === 'deleteRemote' || (change.kind === 'conflict' && preferLocal);
      if (useLocal) {
        if (change.local) await api.writePeer(book, change.local, !change.remote);
        else await api.deletePeer(book, change.id);
        writes++;
        expected = expected.filter((p: ApiPeer) => p.id !== change.id);
        if (change.local) expected.push(change.local);
      } else if (change.remote) pull.push(change.remote);
      else remove.push(change.id);
    }
    ApiBookSync.checkPlan(api, book, plan);
    trace.event('verify');
    const verified = (await api.peers(book, true)).filter((p: ApiPeer) => ApiBookSync.syncableId(p.id, plan.includeDirect));
    ApiBookSync.checkPlan(api, book, plan);
    if (expected.length !== verified.length || expected.some((p: ApiPeer) =>
      !ApiBookSync.same(p, verified.find((v: ApiPeer) => v.id === p.id)))) {
      throw new ApiFailure('服务器未完整保存或又有修改，请重新预览；未更新同步基线');
    }
    trace.event('write_local', { writes: writes, items: pull.length, deletions: remove.length });
    const staged = ApiAddressBookImport.prepare(book, pull);
    const scope = ApiBookSync.scope();
    staged.rows = staged.rows.filter((p: Record<string, string>) => p.serverScope !== scope || !remove.includes(p.remoteId));
    const local = new Map<string, string>();
    for (const row of staged.rows) {
      if (row.serverScope !== scope) continue;
      const peer = pull.find((p: ApiPeer) => p.id === row.remoteId);
      if (peer) row.name = peer.name; // Password, group and performance settings stay local.
      local.set(row.remoteId, row.name || row.remoteId);
    }
    // Only an actual, unambiguous local copy can later imply a deletion.
    const checkpoint = verified.filter((p: ApiPeer) => !skipped.has(ApiBookSync.identity(p.id)));
    if (checkpoint.some((p: ApiPeer) => local.get(p.id) !== p.name)) {
      throw new ApiFailure('本地地址簿保存未确认，请刷新后重新预览');
    }
    ApiAddressBookImport.commit(staged, { key: plan.key, before: plan.baseline, after: JSON.stringify(checkpoint) });
    trace.end('completed', { writes: writes, items: plan.changes.length });
    } catch (error) { trace.fail(error as Object, { writes: writes }); throw error as Error; }
  }
}
