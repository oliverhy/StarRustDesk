import { util } from '@kit.ArkTS';
import { ApiBook, ApiPeer, ApiFailure } from './RustDeskApiService';
import { RustDeskNapi } from './RustDeskNapi';
import { CloudSyncService } from './CloudSyncService';
import { SavedConnectionEditing } from '../model/SavedConnectionEditing';

interface SavedGroup { id: string; name: string; expanded: boolean; }
export interface BookCheckpoint { key: string; before: string; after: string; }
export interface BookImport {
  beforeRows: string;
  beforeGroups: string;
  rows: Record<string, string>[];
  groups: string;
  added: number;
}

export class ApiAddressBookImport {
  static importSelected(book: ApiBook, peers: ApiPeer[]): number {
    if (peers.length === 0) throw new ApiFailure('请先选择要导入的设备');
    const staged = ApiAddressBookImport.prepare(book, peers);
    if (staged.added > 0) ApiAddressBookImport.commit(staged);
    return staged.added;
  }

  static prepare(book: ApiBook, peers: ApiPeer[]): BookImport {
    const oldRows = RustDeskNapi.getOption('saved-connections');
    const oldGroups = RustDeskNapi.getOption('saved-connection-groups');
    let rows: Record<string, string>[];
    let groups: SavedGroup[];
    try {
      rows = JSON.parse(oldRows || '[]') as Record<string, string>[];
      groups = JSON.parse(oldGroups || '[]') as SavedGroup[];
      if (!Array.isArray(rows) || !Array.isArray(groups) || rows.some((row: Record<string, string>) =>
        !row || typeof row.remoteId !== 'string')) throw new Error('invalid');
    } catch (_e) { throw new ApiFailure('本地连接数据异常，已取消导入，未覆盖原数据'); }
    const groupId = `api-${util.generateRandomUUID(true)}`;
    const scope = SavedConnectionEditing.network(RustDeskNapi.getOption('custom-rendezvous-server'), RustDeskNapi.getOption('key'));
    let added = 0;
    for (const peer of peers) {
      if (rows.some((row: Record<string, string>) => SavedConnectionEditing.sameEndpoint(row.remoteId, peer.id) &&
        (row.serverScope === scope || SavedConnectionEditing.legacyScope(row.serverScope) ||
          SavedConnectionEditing.validScope(row.serverScope) === 'network-invalid'))) continue;
      const id = `api-peer-${util.generateRandomUUID(true)}`;
      const newRow: Record<string, string> = {};
      newRow['id'] = id;
      newRow['name'] = peer.name;
      newRow['remoteId'] = peer.id;
      newRow['serverScope'] = scope;
      newRow['credentialAlias'] = id;
      newRow['performancePreset'] = 'smooth';
      newRow['groupId'] = groupId;
      rows.push(newRow);
      added++;
    }
    if (added > 0) groups.push({ id: groupId, name: `地址簿 · ${book.name}`.slice(0, 80), expanded: true });
    return { beforeRows: oldRows, beforeGroups: oldGroups, rows: rows,
      groups: added > 0 ? JSON.stringify(groups) : oldGroups, added: added };
  }

  static commit(staged: BookImport, checkpoint?: BookCheckpoint): void {
    const keys = ['saved-connections', 'saved-connection-groups'];
    const before = [staged.beforeRows, staged.beforeGroups];
    const rows = staged.rows.length === 0 && !staged.beforeRows ? '' : JSON.stringify(staged.rows);
    const after = [rows, staged.groups];
    if (checkpoint) {
      keys.push(checkpoint.key); before.push(checkpoint.before); after.push(checkpoint.after);
    }
    const result = RustDeskNapi.commitCloudRestore(keys, before, after);
    if (result === -3) throw new ApiFailure('账号或本地数据已变化，请重新预览');
    if (result !== 0 || !keys.every((key: string, i: number) => RustDeskNapi.getOption(key) === after[i])) {
      throw new ApiFailure('本地地址簿保存未确认，请刷新后重新预览');
    }
    if (before[0] === after[0] && before[1] === after[1]) return;
    CloudSyncService.markLocalChanged();
    AppStorage.setOrCreate('savedConnectionsCloudRevision',
      (AppStorage.get<number>('savedConnectionsCloudRevision') ?? 0) + 1);
  }
}
