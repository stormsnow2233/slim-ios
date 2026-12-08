import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import { useColorScheme } from 'react-native';
import { callBridge, subscribeBridgeEvents } from '../native/bridge';
import { getAppPalette, getReaderColors, type AppPalette } from '../theme/theme';
import type {
  AppPreferences,
  Book,
  ComicEpisode,
  ComicItem,
  ComicSourceInfo,
  OTACheckResult,
  OTAInfo,
  SourceDiagnostic,
  TTSSpeechState,
  TabKey,
} from '../types/shijuan';

export type Route =
  | { name: 'root' }
  | { name: 'bookDetail'; bookID: string }
  | { name: 'novelReader'; bookID: string; chapterID?: number }
  | { name: 'comicDetail'; comic: ComicItem }
  | {
      name: 'comicReader';
      comic: ComicItem;
      chapters: ComicEpisode[];
      episodeIndex: number;
    };

interface BootstrapPayload {
  books: Book[];
  comicShelf: ComicItem[];
  recentComics: ComicItem[];
  comicSources: ComicSourceInfo[];
  isOnline: boolean;
  preferences: AppPreferences;
  ota: OTAInfo;
  safeAreaInsets?: { top: number; bottom: number };
}

export interface SearchProgressState {
  keyword: string;
  diagnostics: SourceDiagnostic[];
  results: Book[];
}

export interface NovelCacheProgressItem {
  done: number;
  total: number;
}

export interface ComicCacheProgressItem {
  done: number;
  total: number;
}

export interface OTAProgressState {
  progress: number;
  message: string;
}

const DEFAULT_PREFS: AppPreferences = {
  'reader.fontSize': 19,
  'reader.lineHeight': 1.75,
  'reader.pageMode': 'slide',
  'reader.theme': 0,
  'reader.showProgress': false,
  'comic.jm.enabled': false,
  'comic.reader.mode': 'scroll',
  'comic.reader.zoom': true,
  'eink.enabled': false,
  'eink.panel': 'oled',
  'eink.lcdDark': false,
  'dev.enabled': false,
  'ota.customMirror': '',
  'ota.autoCheck': true,
  'ota.ignoredVersion': '',
  novelBackgroundUri: '',
};

const DEFAULT_TTS: TTSSpeechState = {
  isPlaying: false,
  isPaused: false,
  rateMultiplier: 1.0,
  progressText: '',
};

interface AppContextValue {
  ready: boolean;
  palette: AppPalette;
  readerColors: { bgHex: string; fgHex: string };
  books: Book[];
  setBooks: React.Dispatch<React.SetStateAction<Book[]>>;
  upsertBook: (book: Book) => void;
  comicShelf: ComicItem[];
  setComicShelf: React.Dispatch<React.SetStateAction<ComicItem[]>>;
  recentComics: ComicItem[];
  setRecentComics: React.Dispatch<React.SetStateAction<ComicItem[]>>;
  comicSources: ComicSourceInfo[];
  isOnline: boolean;
  isInReader: boolean;
  setInReader: (active: boolean) => void;
  preferences: AppPreferences;
  setPreference: <K extends keyof AppPreferences>(
    key: K,
    value: AppPreferences[K],
  ) => Promise<void>;
  ota: OTAInfo | null;
  setOta: React.Dispatch<React.SetStateAction<OTAInfo | null>>;
  pendingUpdate: OTACheckResult | null;
  setPendingUpdate: React.Dispatch<React.SetStateAction<OTACheckResult | null>>;
  safeInsets: { top: number; bottom: number };
  activeTab: TabKey;
  setActiveTab: (tab: TabKey) => void;
  routeStack: Route[];
  currentRoute: Route;
  pushRoute: (route: Route) => void;
  replaceRoute: (route: Route) => void;
  popRoute: () => void;
  popToRoot: () => void;
  reloadBootstrap: () => Promise<void>;
  refreshNetwork: () => Promise<void>;
  searchProgress: SearchProgressState | null;
  novelCacheProgress: Record<string, NovelCacheProgressItem>;
  comicCacheProgress: Record<string, ComicCacheProgressItem>;
  otaProgress: OTAProgressState | null;
  ttsState: TTSSpeechState;
  setTtsState: React.Dispatch<React.SetStateAction<TTSSpeechState>>;
  toastMessage: string | null;
  showToast: (msg: string) => void;
}

const AppContext = createContext<AppContextValue | null>(null);

export const AppProvider: React.FC<{ children: React.ReactNode }> = ({
  children,
}) => {
  const systemDark = useColorScheme() === 'dark';
  const [ready, setReady] = useState(false);
  const [books, setBooks] = useState<Book[]>([]);
  const [comicShelf, setComicShelf] = useState<ComicItem[]>([]);
  const [recentComics, setRecentComics] = useState<ComicItem[]>([]);
  const [comicSources, setComicSources] = useState<ComicSourceInfo[]>([]);
  const [isOnline, setIsOnline] = useState(true);
  const [isInReader, setIsInReaderState] = useState(false);
  const [preferences, setPreferences] = useState<AppPreferences>(DEFAULT_PREFS);
  const [ota, setOta] = useState<OTAInfo | null>(null);
  const [pendingUpdate, setPendingUpdate] = useState<OTACheckResult | null>(null);
  const [safeInsets, setSafeInsets] = useState<{ top: number; bottom: number }>({
    top: 48,
    bottom: 34,
  });
  const [activeTab, setActiveTabState] = useState<TabKey>('shelf');
  const [routeStack, setRouteStack] = useState<Route[]>([{ name: 'root' }]);

  const [searchProgress, setSearchProgress] = useState<SearchProgressState | null>(
    null,
  );
  const [novelCacheProgress, setNovelCacheProgress] = useState<
    Record<string, NovelCacheProgressItem>
  >({});
  const [comicCacheProgress, setComicCacheProgress] = useState<
    Record<string, ComicCacheProgressItem>
  >({});
  const [otaProgress, setOtaProgress] = useState<OTAProgressState | null>(null);
  const [ttsState, setTtsState] = useState<TTSSpeechState>(DEFAULT_TTS);
  const [toastMessage, setToastMessage] = useState<string | null>(null);
  const toastTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const showToast = useCallback((msg: string) => {
    const trimmed = msg.trim();
    if (!trimmed) {
      return;
    }
    setToastMessage(trimmed);
    if (toastTimer.current) {
      clearTimeout(toastTimer.current);
    }
    toastTimer.current = setTimeout(() => {
      setToastMessage(null);
      toastTimer.current = null;
    }, 2400);
  }, []);

  const upsertBook = useCallback((incoming: Book) => {
    setBooks(prev => {
      const idx = prev.findIndex(b => b.id === incoming.id);
      if (idx === -1) {
        return [incoming, ...prev];
      }
      const next = [...prev];
      next[idx] = incoming;
      return next;
    });
  }, []);

  const applyBootstrap = useCallback((data: BootstrapPayload) => {
    setBooks(data.books ?? []);
    setComicShelf(data.comicShelf ?? []);
    setRecentComics(data.recentComics ?? []);
    setComicSources(data.comicSources ?? []);
    setIsOnline(data.isOnline ?? true);
    if (data.preferences) {
      setPreferences(prev => ({ ...prev, ...data.preferences }));
    }
    if (data.ota) {
      setOta(data.ota);
    }
    if (data.safeAreaInsets) {
      const top = Number(data.safeAreaInsets.top);
      const bottom = Number(data.safeAreaInsets.bottom);
      setSafeInsets({
        top: Number.isFinite(top) && top > 0 ? top : 48,
        bottom: Number.isFinite(bottom) && bottom >= 0 ? bottom : 34,
      });
    }
  }, []);

  const reloadBootstrap = useCallback(async () => {
    try {
      const data = await callBridge<BootstrapPayload>('getBootstrap');
      applyBootstrap(data);
    } catch {
      // Keep existing state on transient error
    }
  }, [applyBootstrap]);

  const refreshNetwork = useCallback(async () => {
    try {
      const res = await callBridge<{ isOnline: boolean }>('refreshNetwork');
      setIsOnline(Boolean(res?.isOnline));
    } catch {
      // Ignore
    }
  }, []);

  const setInReader = useCallback((active: boolean) => {
    setIsInReaderState(active);
    callBridge('setInReader', { active }).catch(() => {});
  }, []);

  const setPreference = useCallback(
    async <K extends keyof AppPreferences>(
      key: K,
      value: AppPreferences[K],
    ) => {
      setPreferences(prev => ({ ...prev, [key]: value }));
      try {
        const updated = await callBridge<AppPreferences>('setPreference', {
          key,
          value,
        });
        if (updated) {
          setPreferences(prev => ({ ...prev, ...updated }));
        }
      } catch (err: any) {
        showToast(err?.message || '保存设置失败');
      }
    },
    [showToast],
  );

  const setActiveTab = useCallback(
    (tab: TabKey) => {
      setActiveTabState(tab);
      setRouteStack([{ name: 'root' }]);
      setInReader(false);
    },
    [setInReader],
  );

  const pushRoute = useCallback((route: Route) => {
    setRouteStack(prev => [...prev, route]);
  }, []);

  const replaceRoute = useCallback((route: Route) => {
    setRouteStack(prev =>
      prev.length <= 1 ? [route] : [...prev.slice(0, -1), route],
    );
  }, []);

  const popRoute = useCallback(() => {
    setRouteStack(prev => (prev.length > 1 ? prev.slice(0, -1) : prev));
  }, []);

  const popToRoot = useCallback(() => {
    setRouteStack([{ name: 'root' }]);
  }, []);

  useEffect(() => {
    let alive = true;
    (async () => {
      try {
        const data = await callBridge<BootstrapPayload>('getBootstrap');
        if (!alive) {
          return;
        }
        applyBootstrap(data);
        const confirmed = await callBridge<OTAInfo>('confirmBundleBoot');
        if (alive && confirmed) {
          setOta(confirmed);
        }
        const autoCheck = data.preferences?.['ota.autoCheck'] ?? true;
        const ignoredVer = (data.preferences?.['ota.ignoredVersion'] ?? '').trim();
        const customMirror = (data.preferences?.['ota.customMirror'] ?? '').trim();
        if (alive && autoCheck && (data.isOnline ?? true)) {
          setTimeout(() => {
            if (!alive) {
              return;
            }
            callBridge<OTACheckResult>('checkOTAUpdate', { customMirror })
              .then(info => {
                if (
                  alive &&
                  info &&
                  (info.hasUpdate || info.requiresNativeUpgrade) &&
                  info.remoteBundleVersion !== ignoredVer
                ) {
                  setPendingUpdate(info);
                }
              })
              .catch(() => {});
          }, 900);
        }
      } catch {
        // Native bridge not ready or failed
      } finally {
        if (alive) {
          setReady(true);
        }
      }
    })();

    const unsubscribe = subscribeBridgeEvents(evt => {
      if (!evt || !evt.type) {
        return;
      }
      const d = evt.data ?? {};
      switch (evt.type) {
        case 'searchProgress':
          setSearchProgress({
            keyword: String(d.keyword ?? ''),
            diagnostics: Array.isArray(d.diagnostics) ? d.diagnostics : [],
            results: Array.isArray(d.results) ? d.results : [],
          });
          break;
        case 'novelCacheProgress': {
          const bookID = String(d.bookID ?? '');
          if (bookID) {
            setNovelCacheProgress(prev => ({
              ...prev,
              [bookID]: {
                done: Number(d.done ?? 0),
                total: Number(d.total ?? 0),
              },
            }));
          }
          break;
        }
        case 'comicCacheProgress': {
          const comicUrl = String(d.comicUrl ?? '');
          if (comicUrl) {
            setComicCacheProgress(prev => ({
              ...prev,
              [comicUrl]: {
                done: Number(d.done ?? 0),
                total: Number(d.total ?? 0),
              },
            }));
          }
          break;
        }
        case 'otaProgress':
          setOtaProgress({
            progress: Number(d.progress ?? 0),
            message: String(d.message ?? ''),
          });
          break;
        case 'ttsState':
          setTtsState({
            isPlaying: Boolean(d.isPlaying),
            isPaused: Boolean(d.isPaused),
            rateMultiplier: Number(d.rateMultiplier ?? 1.0),
            progressText: String(d.progressText ?? ''),
          });
          break;
        default:
          break;
      }
    });

    return () => {
      alive = false;
      unsubscribe();
      if (toastTimer.current) {
        clearTimeout(toastTimer.current);
      }
    };
  }, [applyBootstrap]);

  const palette = useMemo(
    () => getAppPalette(systemDark, preferences),
    [systemDark, preferences],
  );
  const readerColors = useMemo(
    () => getReaderColors(systemDark, preferences),
    [systemDark, preferences],
  );
  const currentRoute = routeStack[routeStack.length - 1] ?? { name: 'root' };

  const value: AppContextValue = {
    ready,
    palette,
    readerColors,
    books,
    setBooks,
    upsertBook,
    comicShelf,
    setComicShelf,
    recentComics,
    setRecentComics,
    comicSources,
    isOnline,
    isInReader,
    setInReader,
    preferences,
    setPreference,
    ota,
    setOta,
    pendingUpdate,
    setPendingUpdate,
    safeInsets,
    activeTab,
    setActiveTab,
    routeStack,
    currentRoute,
    pushRoute,
    replaceRoute,
    popRoute,
    popToRoot,
    reloadBootstrap,
    refreshNetwork,
    searchProgress,
    novelCacheProgress,
    comicCacheProgress,
    otaProgress,
    ttsState,
    setTtsState,
    toastMessage,
    showToast,
  };

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
};

export function useApp(): AppContextValue {
  const ctx = useContext(AppContext);
  if (!ctx) {
    throw new Error('useApp must be used within AppProvider');
  }
  return ctx;
}
