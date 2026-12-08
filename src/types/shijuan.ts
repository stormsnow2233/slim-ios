export type PageTurnMode = 'scroll' | 'slide' | 'manga' | 'curl';

export interface Chapter {
  id: number;
  title: string;
  url?: string | null;
  isCached: boolean;
  isLocked?: boolean | null;
  volume?: string | null;
}

export interface Book {
  id: string;
  title: string;
  author: string;
  progress: number;
  isDownloaded: boolean;
  sourceURL?: string | null;
  sourceName: string;
  coverURL?: string | null;
  intro: string;
  isImported: boolean;
  currentChapterID?: number | null;
  onShelf: boolean;
  lastReadAt?: number | null;
  chapterCount: number;
  cachedCount: number;
  chapters: Chapter[];
}

export interface SourceDiagnostic {
  id: string;
  name: string;
  status: string;
  elapsedMs?: number | null;
}

export interface NovelSegment {
  kind: 'text' | 'image';
  text?: string;
  uri?: string;
}

export interface PaginatedSlice {
  kind: 'text' | 'image';
  location: number;
  length: number;
  text?: string;
  uri?: string;
}

export interface ComicSourceInfo {
  id: string;
  name: string;
  base?: string;
}

export interface ComicItem {
  id: string;
  title: string;
  url: string;
  sourceId: string;
  sourceName: string;
  coverURL?: string | null;
  author?: string | null;
  summary?: string | null;
  latest?: string | null;
  isJM: boolean;
}

export interface ComicEpisode {
  title: string;
  url: string;
  isCached?: boolean;
}

export interface ComicDetailPayload {
  comic: ComicItem;
  chapters: ComicEpisode[];
  lastChapterUrl?: string | null;
  isOffline: boolean;
  offlineNote?: string;
}

export interface ComicPageListPayload {
  images: string[];
  referer: string;
  isCached: boolean;
  savedPage: number;
  isJM: boolean;
}

export interface AppPreferences {
  'reader.fontSize': number;
  'reader.lineHeight': number;
  'reader.pageMode': PageTurnMode;
  'reader.theme': number;
  'reader.showProgress': boolean;
  'comic.jm.enabled': boolean;
  'comic.reader.mode': PageTurnMode;
  'comic.reader.zoom': boolean;
  'eink.enabled': boolean;
  'eink.panel': 'oled' | 'lcd';
  'eink.lcdDark': boolean;
  'dev.enabled': boolean;
  'ota.customMirror': string;
  'ota.autoCheck': boolean;
  'ota.ignoredVersion': string;
  novelBackgroundUri: string;
}

export interface OTAInfo {
  nativeVersion: string;
  nativeBuild: number;
  builtinBundleVersion: string;
  builtinBundleNumber: number;
  activeBundleVersion: string;
  activeBundleNumber: number;
  isHotUpdated: boolean;
  activeSha256: string;
  installedAt: string;
  changelog: string;
  sourceBaseURL: string;
  customMirror: string;
}

export interface OTACheckResult {
  hasUpdate: boolean;
  requiresNativeUpgrade: boolean;
  minNativeBuild: number;
  nativeBuild: number;
  activeBundleNumber: number;
  activeBundleVersion: string;
  remoteBundleNumber: number;
  remoteBundleVersion: string;
  commit: string;
  updatedAt: string;
  changelog: string;
  bundleSize: number;
  bundleSha256: string;
  sourceBaseURL: string;
}

export interface CustomSource {
  id: string;
  name: string;
  baseURL: string;
  enabled: boolean;
}

export interface RuleSourceItem {
  id: string;
  name: string;
  baseURL: string;
  enabled: boolean;
  isComic: boolean;
}

export interface SourcesConfig {
  zlibEnabled: boolean;
  fanqieEnabled: boolean;
  customSources: CustomSource[];
  ruleSources: RuleSourceItem[];
}

export interface TTSSpeechState {
  isPlaying: boolean;
  isPaused: boolean;
  rateMultiplier: number;
  progressText: string;
}

export interface CacheSummaryPayload {
  books: Array<{ id: string; title: string; cachedCount: number }>;
  comics: Array<{ title: string; url: string; episodeCount: number; sizeText: string }>;
  diskBytes: number;
  diskText: string;
}

export type TabKey = 'shelf' | 'search' | 'comics' | 'jm' | 'settings';
