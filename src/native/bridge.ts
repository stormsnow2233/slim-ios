import { NativeEventEmitter, NativeModules } from 'react-native';

const NativeShijuan = NativeModules.ShijuanBridge;
const emitter = NativeShijuan ? new NativeEventEmitter(NativeShijuan) : null;

export interface BridgeEventPayload {
  type:
    | 'searchProgress'
    | 'novelCacheProgress'
    | 'comicCacheProgress'
    | 'probeProgress'
    | 'otaProgress'
    | 'ttsState'
    | 'ttsChapterFinished';
  data: Record<string, any>;
}

export async function callBridge<T = any>(
  action: string,
  payload: Record<string, unknown> = {},
): Promise<T> {
  if (!NativeShijuan || typeof NativeShijuan.call !== 'function') {
    throw new Error('ShijuanBridge 原生模块未就绪');
  }
  return NativeShijuan.call(action, payload);
}

export function subscribeBridgeEvents(
  listener: (event: BridgeEventPayload) => void,
): () => void {
  if (!emitter) {
    return () => {};
  }
  const sub = emitter.addListener('shijuanEvent', listener);
  return () => sub.remove();
}
