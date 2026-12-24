// Bound one invitation to two distinct private hosts on the same /24.
// The transport checks this again before creating any socket.
export function privatePcAddress(address: string): boolean {
  const parts = address.split('.');
  if (parts.length !== 4) return false;
  for (const part of parts) {
    if (!/^(0|[1-9]\d{0,2})$/.test(part) || Number(part) > 255) return false;
  }
  const a = Number(parts[0]);
  const b = Number(parts[1]);
  const d = Number(parts[3]);
  return d > 0 && d < 255 &&
    (a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168));
}

export function validPcPair(local: string, peer: string): boolean {
  return privatePcAddress(local) && privatePcAddress(peer) && local !== peer &&
    local.slice(0, local.lastIndexOf('.')) === peer.slice(0, peer.lastIndexOf('.'));
}

// WAN is opt-in, never inferred from the peer or a rendezvous packet.
export function validHostPair(local: string, peer: string, internet: boolean): boolean {
  if (!internet) return validPcPair(local, peer);
  if (!privatePcAddress(local)) return false;
  const parts = peer.split('.');
  if (parts.length !== 4) return false;
  for (const part of parts) {
    if (!/^(0|[1-9]\d{0,2})$/.test(part) || Number(part) > 255) return false;
  }
  const a = Number(parts[0]);
  const b = Number(parts[1]);
  const c = Number(parts[2]);
  return a > 0 && a < 224 && a !== 10 && a !== 127 &&
    !(a === 100 && b >= 64 && b <= 127) && !(a === 169 && b === 254) &&
    !(a === 172 && b >= 16 && b <= 31) && !(a === 192 && (b === 168 ||
      (b === 0 && (c === 0 || c === 2)) || (b === 88 && c === 99))) &&
    !(a === 198 && (b === 18 || b === 19 || (b === 51 && c === 100))) &&
    !(a === 203 && b === 0 && c === 113);
}

export function routeLabel(route: number): string {
  switch (route) {
    case 1: return '局域网直连';
    case 2: return '公网直连 · TCP';
    case 3: return '公网直连 · UDP';
    case 4: return '自建中继 · TCP';
    default: return '等待连接';
  }
}

export function pcHostState(state: number, controlling: boolean, progress: number = 0, desktop: boolean = false,
  access: number = 0): string {
  switch (state) {
    case 1:
      if (access > 0) {
        if (progress === 25) return '永久密码正确，等待验证主控';
        if (progress === 21) return '已加密连接，等待永久密码';
        if (progress === 18) return '正在协商连接路径';
        if (progress === 17) return '固定 ID 已上线，等待主控连接';
        if (progress < 17) return '正在注册固定 ID';
      }
      if (progress === 21) return '已加密连接，等待输入配对码';
      if (progress === 20) return '正在建立加密连接';
      if (progress === 19) return '正在建立局域网直连';
      if (progress === 18) return '邀请不匹配，请核对连接地址';
      return '等待主控端配对';
    case 2: return access === 3 ? '可信设备已验证' : '配对成功，等待本机确认';
    case 3: return '请在系统弹窗中选择主屏';
    case 4: return '正在准备主屏画面';
    case 5: return controlling ? (desktop ? '正在被控制 · 主屏桌面' : '正在被控制 · 仅演示窗口') :
      '正在共享主屏 · 仅观看';
    case 6: return '连接已结束';
    case 7: return '连接未完成';
    case 8: return '共享已停止';
    default: return '未开启';
  }
}

// Only a new, independent invitation may follow a pre-auth failure. Never
// replay login data, fall back to another transport after the handshake,
// or grant input again as part of this retry. Unknown failures stay closed.
export function pcHostRetryDelay(reason: number, previous: number): number {
  if (![11, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 62, 64, 65, 66, 67, 68, 69].includes(reason)) return 0;
  const initial = reason === 62 ? 30000 : 5000;
  return Math.min(60000, initial * Math.pow(2, Math.min(4, Math.max(0, previous))));
}

// Local guidance only; the untrusted peer receives the same generic denial.
export function pcHostTrustHint(result: number): string {
  switch (result) {
    case 1: return '主控未启用可信设备 V2。请使用官方 RustDesk 1.5.3 或支持 V2 的客户端，检查安全存储后在前台配对。';
    case 2: return '本机没有有效的信任记录。请在前台使用永久密码完成设备配对。';
    case 3: return '主控未发送信任凭证。请在前台用永久密码连接，验证时勾选「信任此设备」。';
    case 4: return '信任凭证、主控身份或来源网络不匹配。请核对来访者，确认是本人后在前台重新配对。';
    case 6: return '主控标识格式不受支持，无法登记信任。请使用同一 ID 服务和设备 ID 连接。';
    case 7: return '可信设备已满。如需添加新设备，请先在「被控安全」中移除不再使用的设备。';
    default: return '';
  }
}

export function pcHostReason(reason: number, fixed: boolean = false): string {
  if (fixed) {
    switch (reason) {
      case 11: return '固定 ID 未上线，请核对自建服务器、网络和公钥。';
      case 17: return '未收到连接请求，请确认主控使用相同的 ID 服务器和公钥。';
      case 18: return '协商未完成，请核对连接范围、主控出口地址和自建中继设置。';
      case 67: return '主控请求的中继与本机配置不一致，已拒绝连接。';
      case 68: return '中继连接失败，请检查两端配置和网络。';
      case 69: return '请求未满足加密或远程桌面要求，已拒绝连接。';
      case 22: return '永久密码不正确，本次连接已结束。';
      case 24: return '输入永久密码超时。';
      case 25: return '主控未完成本机验证码验证。';
      case 26: return '本机验证码不正确，本次连接已结束。';
      case 27: return '本机验证码验证超时。';
      case 61: return '固定 ID 已被占用，未覆盖原设备。';
      case 62: return '服务器要求降低注册频率，请稍后重试。';
      case 63: return '服务器拒绝注册，未更改服务器配置。';
      case 64: return '此服务器要求的权限或审计策略暂不支持，已拒绝连接。';
      case 65: return '后台仅允许已验证的可信设备，请在本机重新配对。';
      case 66: return '服务器未确认在线状态，请检查网络。';
    }
  }
  switch (reason) {
    case 11: return '等待超时或配对失败，请检查两端地址并重新生成邀请。';
    case 12: return '未在规定时间内完成共享授权。';
    case 13: return '主控端已离开或连接中断。';
    case 16: return '无法启动临时服务，请检查本机地址和端口占用。';
    case 17: return '没有收到指定电脑的有效连接请求。请确认局域网地址，使用新的完整邀请重试。';
    case 18: return '邀请地址不匹配或连接模式不支持。请复制完整地址，不要强制中继。';
    case 19: return '已收到邀请请求，但局域网直连未建立。请确认两台电脑可以互访。';
    case 20: return '加密握手未完成。请核对完整邀请地址并使用兼容的主控端。';
    case 21: return '加密已建立，但主控端退出或登录请求不兼容。请重新邀请。';
    case 22: return '配对码不匹配。请重新生成邀请，输入新配对码，不要使用已保存的密码。';
    case 23: return '配对通过，但主控端未声明支持 H.264 解码。';
    case 24: return '输入配对码超时，请重新生成邀请。';
    case 31: return '已从系统停止共享。';
    case 32: return '本次只支持主屏，请重新连接并选择主屏。';
    case 33: return '主屏采集失败或未获得系统授权。';
    case 34: return '已转入后台，会话已关闭。';
    case 35: return '暂未收到主屏画面，已关闭连接。';
    case 36: return '主屏布局已变化，请重新连接。';
    case 37: return '无法编码主屏画面。';
    case 41: return '本机屏幕录制权限不可用，共享已停止。';
    case 42: return '屏幕已关闭、已锁定或状态检查中断，已停止共享。';
    default: return '未保留配对码及控制权限。';
  }
}
