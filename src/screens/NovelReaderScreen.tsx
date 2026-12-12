import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  Image,
  Linking,
  Modal,
  ScrollView,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
  type LayoutChangeEvent,
  type NativeScrollEvent,
  type NativeSyntheticEvent,
} from 'react-native';
import { CachedImage } from '../components/CachedImage';
import { StepHapticSlider } from '../components/StepHapticSlider';
import { useApp } from '../context/AppContext';
import { callBridge, subscribeBridgeEvents } from '../native/bridge';
import { ShijuanCurlPager, ShijuanZoomImage } from '../native/NativeViews';
import type {
  Book,
  Chapter,
  NovelSegment,
  PageTurnMode,
  PaginatedSlice,
} from '../types/shijuan';

interface Props {
  bookID: string;
  initialChapterID?: number;
}

interface ChapterPayload {
  content: string;
  segments: NovelSegment[];
  error?: string | null;
  websiteURL?: string | null;
  savedRatio?: number | null;
  book?: Book | null;
}

interface PaginatePayload {
  slices: PaginatedSlice[];
  lineSpacing: number;
  totalLength: number;
  initialPage: number;
  initialOffset: number;
}

const MODE_LABELS: Array<{ key: PageTurnMode; label: string }> = [
  { key: 'curl', label: '仿真' },
  { key: 'slide', label: '平移' },
  { key: 'manga', label: '右翻' },
  { key: 'scroll', label: '滚动' },
];

const THEME_LABELS: Array<{ key: number; label: string }> = [
  { key: 0, label: '默认' },
  { key: 1, label: '羊皮纸' },
  { key: 2, label: '夜间' },
];

export const NovelReaderScreen: React.FC<Props> = ({
  bookID,
  initialChapterID,
}) => {
  const {
    palette,
    readerColors,
    books,
    upsertBook,
    preferences,
    setPreference,
    setInReader,
    popRoute,
    safeInsets,
    ttsState,
    showToast,
  } = useApp();

  const book = useMemo(
    () => books.find(b => b.id === bookID) ?? null,
    [books, bookID],
  );
  const chapters: Chapter[] = useMemo(() => book?.chapters ?? [], [book]);

  const [chapterID, setChapterID] = useState<number>(() => {
    if (initialChapterID != null) {
      return initialChapterID;
    }
    if (book?.currentChapterID != null) {
      return book.currentChapterID;
    }
    return book?.chapters[0]?.id ?? 0;
  });

  const [loading, setLoading] = useState(true);
  const [chapterError, setChapterError] = useState<string | null>(null);
  const [websiteURL, setWebsiteURL] = useState<string | null>(null);
  const [bodyText, setBodyText] = useState('');
  const [segments, setSegments] = useState<NovelSegment[]>([]);
  const [savedRatio, setSavedRatio] = useState<number>(0);

  const [slices, setSlices] = useState<PaginatedSlice[]>([]);
  const [lineSpacing, setLineSpacing] = useState(12);
  const [totalLength, setTotalLength] = useState(1);
  const [currentPage, setCurrentPage] = useState(0);

  const [viewport, setViewport] = useState({ width: 0, height: 0 });
  const [hudVisible, setHudVisible] = useState(false);
  const [catalogOpen, setCatalogOpen] = useState(false);
  const [previewUri, setPreviewUri] = useState<string | null>(null);

  const pagerRef = useRef<FlatList<PaginatedSlice>>(null);
  const scrollRef = useRef<ScrollView>(null);
  const scrollContentHeight = useRef(0);
  const restoredScrollForChapter = useRef<number | null>(null);
  const keepOffsetRef = useRef<number | undefined>(undefined);

  const pageMode = preferences['reader.pageMode'];
  const fontSize = preferences['reader.fontSize'];
  const lineHeight = preferences['reader.lineHeight'];
  const showProgress = preferences['reader.showProgress'];
  const bgImageUri = preferences.novelBackgroundUri;
  const einkEnabled = preferences['eink.enabled'];

  useEffect(() => {
    setInReader(true);
    return () => {
      setInReader(false);
      callBridge('ttsStop').catch(() => {});
    };
  }, [setInReader]);

  const chapterIndex = useMemo(
    () => Math.max(0, chapters.findIndex(c => c.id === chapterID)),
    [chapters, chapterID],
  );
  const currentChapter = chapters[chapterIndex] ?? null;
  const nextChapter =
    chapterIndex + 1 < chapters.length ? chapters[chapterIndex + 1] : null;
  const prevChapter = chapterIndex > 0 ? chapters[chapterIndex - 1] : null;

  const loadChapter = useCallback(
    async (targetChapterId: number, startFromLastPage = false) => {
      setLoading(true);
      setChapterError(null);
      setWebsiteURL(null);
      restoredScrollForChapter.current = null;
      keepOffsetRef.current = startFromLastPage ? Number.MAX_SAFE_INTEGER : undefined;

      try {
        const res = await callBridge<ChapterPayload>('getChapterContent', {
          bookID,
          chapterID: targetChapterId,
        });
        if (res.book) {
          upsertBook(res.book);
        }
        setBodyText(res.content ?? '');
        setSegments(res.segments ?? []);
        setSavedRatio(res.savedRatio ?? 0);
        setChapterError(res.error ?? null);
        setWebsiteURL(res.websiteURL ?? null);
      } catch (err: any) {
        setChapterError(err?.message || '加载章节失败');
        setBodyText('');
        setSegments([]);
      } finally {
        setLoading(false);
      }
    },
    [bookID, upsertBook],
  );

  useEffect(() => {
    if (chapterID != null) {
      loadChapter(chapterID);
    }
  }, [chapterID, loadChapter]);

  // Paginate whenever bodyText, viewport dimensions, fontSize, or lineHeight change in paged modes
  useEffect(() => {
    if (
      pageMode === 'scroll' ||
      !bodyText ||
      viewport.width < 80 ||
      viewport.height < 80
    ) {
      return;
    }
    let alive = true;
    callBridge<PaginatePayload>('paginateChapter', {
      bookID,
      chapterID,
      chapterTitle: currentChapter?.title ?? '',
      bodyText,
      width: viewport.width,
      height: viewport.height,
      fontSize,
      lineHeight,
      keepOffset:
        keepOffsetRef.current != null
          ? keepOffsetRef.current
          : slices[currentPage]?.location,
    })
      .then(res => {
        if (!alive) {
          return;
        }
        const wasEndJump = keepOffsetRef.current === Number.MAX_SAFE_INTEGER;
        keepOffsetRef.current = undefined;
        const nextSlices = res.slices ?? [];
        setSlices(nextSlices);
        setLineSpacing(res.lineSpacing ?? 12);
        setTotalLength(res.totalLength ?? 1);
        const initIdx = wasEndJump
          ? Math.max(0, nextSlices.length - 1)
          : Math.min(Math.max(0, res.initialPage ?? 0), Math.max(0, nextSlices.length - 1));
        setCurrentPage(initIdx);
        if (pageMode !== 'curl' && nextSlices.length > 0) {
          requestAnimationFrame(() => {
            pagerRef.current?.scrollToIndex({
              index: initIdx,
              animated: false,
            });
          });
        }
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
    // Intentionally re-paginate on font/viewport/chapter changes only, not on currentPage turn
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    bookID,
    chapterID,
    currentChapter?.title,
    bodyText,
    viewport.width,
    viewport.height,
    fontSize,
    lineHeight,
    pageMode,
  ]);

  // Handle TTS auto-advance when current chapter finishes reading aloud
  useEffect(() => {
    const unsub = subscribeBridgeEvents(evt => {
      if (evt.type === 'ttsChapterFinished' && nextChapter) {
        setChapterID(nextChapter.id);
        callBridge<ChapterPayload>('getChapterContent', {
          bookID,
          chapterID: nextChapter.id,
        })
          .then(res => {
            if (res.content) {
              callBridge('ttsStart', { text: res.content }).catch(() => {});
            }
          })
          .catch(() => {});
      }
    });
    return unsub;
  }, [bookID, nextChapter]);

  const persistPage = useCallback(
    (pageIdx: number) => {
      const loc = slices[pageIdx]?.location ?? 0;
      callBridge('saveNovelPosition', {
        bookID,
        chapterID,
        page: pageIdx,
        offset: loc,
        totalLength,
      }).catch(() => {});
    },
    [bookID, chapterID, slices, totalLength],
  );

  const goPrevChapter = useCallback(
    (endOfChapter = false) => {
      if (!prevChapter) {
        showToast('已经是第一章');
        return;
      }
      if (endOfChapter) {
        keepOffsetRef.current = Number.MAX_SAFE_INTEGER;
      }
      setChapterID(prevChapter.id);
    },
    [prevChapter, showToast],
  );

  const goNextChapter = useCallback(() => {
    if (!nextChapter) {
      showToast('已经是最后一章');
      return;
    }
    setChapterID(nextChapter.id);
  }, [nextChapter, showToast]);

  const jumpToPage = useCallback(
    (targetPage: number) => {
      const clamped = Math.min(Math.max(0, targetPage), Math.max(0, slices.length - 1));
      setCurrentPage(clamped);
      persistPage(clamped);
      if (pageMode === 'slide' || pageMode === 'manga') {
        pagerRef.current?.scrollToIndex({ index: clamped, animated: !einkEnabled });
      }
    },
    [slices.length, persistPage, pageMode, einkEnabled],
  );

  const handleViewportLayout = (e: LayoutChangeEvent) => {
    const { width, height } = e.nativeEvent.layout;
    if (
      Math.abs(width - viewport.width) > 1 ||
      Math.abs(height - viewport.height) > 1
    ) {
      setViewport({ width, height });
    }
  };

  const restoreScrollPositionIfReady = () => {
    if (
      pageMode !== 'scroll' ||
      restoredScrollForChapter.current === chapterID ||
      viewport.height <= 0 ||
      scrollContentHeight.current <= viewport.height
    ) {
      return;
    }
    restoredScrollForChapter.current = chapterID;
    if (savedRatio > 0 && savedRatio <= 1) {
      const y = savedRatio * (scrollContentHeight.current - viewport.height);
      scrollRef.current?.scrollTo({ y, animated: false });
    }
  };

  const onScrollProgress = (e: NativeSyntheticEvent<NativeScrollEvent>) => {
    const maxY = Math.max(1, e.nativeEvent.contentSize.height - viewport.height);
    const ratio = Math.min(1, Math.max(0, e.nativeEvent.contentOffset.y / maxY));
    callBridge('saveNovelPosition', {
      bookID,
      chapterID,
      scrollRatio: ratio,
    }).catch(() => {});
  };

  const toggleTTS = async () => {
    try {
      if (!ttsState.isPlaying) {
        if (!bodyText) {
          showToast('当前章节没有可朗读正文');
          return;
        }
        await callBridge('ttsStart', { text: bodyText });
      } else {
        await callBridge('ttsTogglePause');
      }
    } catch (err: any) {
      showToast(err?.message || '朗读启动失败');
    }
  };

  const onSlideTap = (locationX: number) => {
    if (viewport.width <= 0) {
      return;
    }
    const ratio = locationX / viewport.width;
    if (ratio >= 0.3 && ratio <= 0.7) {
      setHudVisible(v => !v);
      return;
    }
    const isManga = pageMode === 'manga';
    const delta =
      ratio < 0.3 ? (isManga ? 1 : -1) : isManga ? -1 : 1;
    const target = currentPage + delta;
    if (target < 0) {
      goPrevChapter(true);
    } else if (target >= slices.length) {
      goNextChapter();
    } else {
      jumpToPage(target);
    }
  };

  const topInset = Math.max(12, safeInsets.top);
  const bottomInset = Math.max(12, safeInsets.bottom);

  return (
    <View style={[styles.container, { backgroundColor: readerColors.bgHex }]}>
      {!!bgImageUri && !einkEnabled && (
        <Image
          source={{ uri: bgImageUri }}
          style={[StyleSheet.absoluteFillObject, { opacity: 0.25 }]}
          resizeMode="cover"
        />
      )}

      <View
        style={[
          styles.readerArea,
          { paddingTop: topInset, paddingBottom: showProgress ? 26 : bottomInset },
        ]}
        onLayout={handleViewportLayout}
      >
        {loading ? (
          <View style={styles.centerBox}>
            <ActivityIndicator size="large" color={palette.accent} />
            <Text style={[styles.statusMsg, { color: readerColors.fgHex }]}>
              正在加载章节…
            </Text>
            <TouchableOpacity
              onPress={popRoute}
              style={[styles.btnPill, { backgroundColor: palette.surface, marginTop: 6 }]}
            >
              <Text style={[styles.btnPillText, { color: palette.text }]}>
                ‹ 返回上一页
              </Text>
            </TouchableOpacity>
          </View>
        ) : chapterError && !bodyText ? (
          <View style={styles.centerBox}>
            <Text style={[styles.statusMsg, { color: readerColors.fgHex }]}>
              {chapterError}
            </Text>
            <View style={styles.errorActions}>
              <TouchableOpacity
                onPress={() => loadChapter(chapterID)}
                style={[styles.btnPill, { backgroundColor: palette.accent }]}
              >
                <Text style={styles.btnPillText}>重试加载</Text>
              </TouchableOpacity>
              {!!websiteURL && (
                <TouchableOpacity
                  onPress={() => Linking.openURL(websiteURL)}
                  style={[styles.btnPill, { backgroundColor: palette.surface }]}
                >
                  <Text style={[styles.btnPillText, { color: palette.text }]}>
                    打开原网页
                  </Text>
                </TouchableOpacity>
              )}
              <TouchableOpacity
                onPress={popRoute}
                style={[styles.btnPill, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.btnPillText, { color: palette.text }]}>
                  返回
                </Text>
              </TouchableOpacity>
            </View>
          </View>
        ) : pageMode === 'scroll' ? (
          <ScrollView
            ref={scrollRef}
            onScrollEndDrag={onScrollProgress}
            onMomentumScrollEnd={onScrollProgress}
            onContentSizeChange={(_, h) => {
              scrollContentHeight.current = h;
              restoreScrollPositionIfReady();
            }}
            contentContainerStyle={styles.scrollContent}
          >
            <TouchableOpacity
              activeOpacity={1}
              onPress={() => setHudVisible(v => !v)}
            >
              <Text
                style={[
                  styles.scrollChapterTitle,
                  { color: readerColors.fgHex },
                ]}
              >
                {currentChapter?.title}
              </Text>
              {segments.map((seg, idx) =>
                seg.kind === 'image' && seg.uri ? (
                  <TouchableOpacity
                    key={`img-${idx}`}
                    onPress={() => setPreviewUri(seg.uri!)}
                    style={styles.inlineImageWrap}
                  >
                    <CachedImage
                      url={seg.uri}
                      style={styles.inlineImage}
                      aspectRatio={0.75}
                      resizeMode="contain"
                    />
                  </TouchableOpacity>
                ) : (
                  <Text
                    key={`txt-${idx}`}
                    style={{
                      color: readerColors.fgHex,
                      fontSize,
                      lineHeight: fontSize * lineHeight,
                    }}
                  >
                    {seg.text}
                  </Text>
                ),
              )}
              <View style={styles.scrollChapterFooter}>
                <TouchableOpacity
                  onPress={() => goPrevChapter(false)}
                  style={[
                    styles.footerTurnBtn,
                    { borderColor: palette.border },
                  ]}
                >
                  <Text style={{ color: readerColors.fgHex }}>上一章</Text>
                </TouchableOpacity>
                <TouchableOpacity
                  onPress={goNextChapter}
                  style={[
                    styles.footerTurnBtn,
                    { borderColor: palette.border },
                  ]}
                >
                  <Text style={{ color: readerColors.fgHex }}>下一章</Text>
                </TouchableOpacity>
              </View>
            </TouchableOpacity>
          </ScrollView>
        ) : pageMode === 'curl' ? (
          viewport.width > 0 &&
          viewport.height > 0 &&
          slices.length > 0 && (
            <ShijuanCurlPager
              style={StyleSheet.absoluteFill}
              pages={slices.map(s => ({
                kind: s.kind,
                text: s.text,
                uri: s.uri,
              }))}
              currentPage={currentPage}
              paperColorHex={readerColors.bgHex}
              textColorHex={readerColors.fgHex}
              fontSize={fontSize}
              lineSpacing={lineSpacing}
              isComic={false}
              hasNextBoundary={Boolean(nextChapter)}
              nextBoundaryTitle={nextChapter?.title ?? ''}
              onPageChanged={e => {
                const p = e.nativeEvent.page;
                setCurrentPage(p);
                persistPage(p);
              }}
              onBoundaryReached={e => {
                if (e.nativeEvent.delta < 0) {
                  goPrevChapter(true);
                } else {
                  goNextChapter();
                }
              }}
              onCenterTap={() => setHudVisible(v => !v)}
              onPreviewImage={e => {
                if (e.nativeEvent?.uri) {
                  setPreviewUri(e.nativeEvent.uri);
                }
              }}
            />
          )
        ) : (
          viewport.width > 0 &&
          viewport.height > 0 && (
            <FlatList
              ref={pagerRef}
              data={slices}
              keyExtractor={(_, i) => `${chapterID}-${i}`}
              horizontal
              pagingEnabled
              inverted={pageMode === 'manga'}
              showsHorizontalScrollIndicator={false}
              initialNumToRender={3}
              getItemLayout={(_, index) => ({
                length: viewport.width,
                offset: viewport.width * index,
                index,
              })}
              onScrollToIndexFailed={() => {}}
              onMomentumScrollEnd={e => {
                const idx = Math.round(
                  e.nativeEvent.contentOffset.x / Math.max(1, viewport.width),
                );
                const clamped = Math.min(
                  Math.max(0, idx),
                  Math.max(0, slices.length - 1),
                );
                setCurrentPage(clamped);
                persistPage(clamped);
              }}
              renderItem={({ item }) => (
                <TouchableOpacity
                  activeOpacity={1}
                  onPress={e => onSlideTap(e.nativeEvent.locationX)}
                  style={{
                    width: viewport.width,
                    height: viewport.height,
                    paddingHorizontal: 22,
                    paddingVertical: 12,
                  }}
                >
                  {item.kind === 'image' && item.uri ? (
                    <View style={styles.sliceImageContainer}>
                      <CachedImage
                        url={item.uri}
                        style={styles.sliceImage}
                        aspectRatio={0.72}
                        resizeMode="contain"
                      />
                      <TouchableOpacity
                        onPress={() => setPreviewUri(item.uri!)}
                        style={[
                          styles.zoomBadge,
                          { backgroundColor: palette.surface },
                        ]}
                      >
                        <Text style={{ color: palette.accent, fontSize: 12 }}>
                          点击放大插图
                        </Text>
                      </TouchableOpacity>
                    </View>
                  ) : (
                    <Text
                      style={{
                        color: readerColors.fgHex,
                        fontSize,
                        lineHeight: fontSize + lineSpacing,
                      }}
                    >
                      {item.text ?? ''}
                    </Text>
                  )}
                </TouchableOpacity>
              )}
            />
          )
        )}
      </View>

      {showProgress && (
        <View
          pointerEvents="none"
          style={[
            styles.bottomStrip,
            { paddingBottom: Math.max(6, bottomInset - 6) },
          ]}
        >
          <Text
            numberOfLines={1}
            style={[
              styles.bottomStripText,
              { color: `${readerColors.fgHex}99` },
            ]}
          >
            {currentChapter?.title ?? book?.title} ·{' '}
            {pageMode === 'scroll'
              ? `${chapterIndex + 1}/${Math.max(1, chapters.length)}章`
              : `${currentPage + 1}/${Math.max(1, slices.length)}页`}
          </Text>
        </View>
      )}

      {hudVisible && (
        <View style={StyleSheet.absoluteFill} pointerEvents="box-none">
          <View
            style={[
              styles.hudTop,
              {
                paddingTop: topInset,
                backgroundColor: palette.card,
                borderBottomColor: palette.border,
              },
            ]}
          >
            <TouchableOpacity onPress={popRoute} style={styles.hudBack}>
              <Text style={[styles.hudBtnText, { color: palette.accent }]}>
                ‹ 返回
              </Text>
            </TouchableOpacity>
            <Text
              numberOfLines={1}
              style={[styles.hudTitle, { color: palette.text }]}
            >
              {currentChapter?.title ?? book?.title}
            </Text>
            <View style={styles.hudTopActions}>
              <TouchableOpacity onPress={toggleTTS}>
                <Text style={[styles.hudBtnText, { color: palette.accent }]}>
                  {ttsState.isPlaying
                    ? ttsState.isPaused
                      ? '继续听'
                      : '暂停听'
                    : '听书'}
                </Text>
              </TouchableOpacity>
              <TouchableOpacity onPress={() => setCatalogOpen(true)}>
                <Text style={[styles.hudBtnText, { color: palette.accent }]}>
                  目录
                </Text>
              </TouchableOpacity>
            </View>
          </View>

          {ttsState.isPlaying && (
            <View
              style={[
                styles.ttsBar,
                {
                  backgroundColor: palette.surface,
                  borderBottomColor: palette.border,
                },
              ]}
            >
              <Text style={{ color: palette.text, fontSize: 12 }}>
                朗读中 {ttsState.progressText}
              </Text>
              <View style={styles.ttsBarActions}>
                <TouchableOpacity
                  onPress={() => callBridge('ttsCycleRate').catch(() => {})}
                >
                  <Text style={{ color: palette.accent, fontSize: 12 }}>
                    {ttsState.rateMultiplier.toFixed(2)}x
                  </Text>
                </TouchableOpacity>
                <TouchableOpacity
                  onPress={() => callBridge('ttsStop').catch(() => {})}
                >
                  <Text style={{ color: palette.danger, fontSize: 12 }}>
                    停止
                  </Text>
                </TouchableOpacity>
              </View>
            </View>
          )}

          <TouchableOpacity
            style={styles.hudDismissArea}
            activeOpacity={1}
            onPress={() => setHudVisible(false)}
          />

          <View
            style={[
              styles.hudBottom,
              {
                paddingBottom: bottomInset,
                backgroundColor: palette.card,
                borderTopColor: palette.border,
              },
            ]}
          >
            {pageMode !== 'scroll' && (
              <StepHapticSlider
                currentPage={currentPage}
                totalPages={Math.max(1, slices.length)}
                onJump={jumpToPage}
              />
            )}

            <View style={styles.hudRow}>
              <TouchableOpacity
                onPress={() => goPrevChapter(false)}
                style={[styles.ctrlPill, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.ctrlText, { color: palette.text }]}>
                  上一章
                </Text>
              </TouchableOpacity>
              <Text
                style={[styles.chapCounter, { color: palette.secondaryText }]}
              >
                {chapterIndex + 1} / {Math.max(1, chapters.length)}
              </Text>
              <TouchableOpacity
                onPress={goNextChapter}
                style={[styles.ctrlPill, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.ctrlText, { color: palette.text }]}>
                  下一章
                </Text>
              </TouchableOpacity>
            </View>

            <View style={styles.hudRow}>
              {MODE_LABELS.map(m => {
                const active = pageMode === m.key;
                return (
                  <TouchableOpacity
                    key={m.key}
                    onPress={() => setPreference('reader.pageMode', m.key)}
                    style={[
                      styles.smallPill,
                      {
                        backgroundColor: active
                          ? palette.accent
                          : palette.surface,
                      },
                    ]}
                  >
                    <Text
                      style={{
                        color: active ? '#FFFFFF' : palette.text,
                        fontSize: 12,
                        fontWeight: '600',
                      }}
                    >
                      {m.label}
                    </Text>
                  </TouchableOpacity>
                );
              })}
            </View>

            <View style={styles.hudRow}>
              <View style={styles.stepperGroup}>
                <TouchableOpacity
                  onPress={() =>
                    setPreference('reader.fontSize', Math.max(14, fontSize - 1))
                  }
                  style={[styles.stepBtn, { backgroundColor: palette.surface }]}
                >
                  <Text style={{ color: palette.text }}>A-</Text>
                </TouchableOpacity>
                <Text style={{ color: palette.text, fontSize: 12 }}>
                  字号 {Math.round(fontSize)}
                </Text>
                <TouchableOpacity
                  onPress={() =>
                    setPreference('reader.fontSize', Math.min(30, fontSize + 1))
                  }
                  style={[styles.stepBtn, { backgroundColor: palette.surface }]}
                >
                  <Text style={{ color: palette.text }}>A+</Text>
                </TouchableOpacity>
              </View>

              <View style={styles.stepperGroup}>
                <TouchableOpacity
                  onPress={() =>
                    setPreference(
                      'reader.lineHeight',
                      Number(Math.max(1.3, lineHeight - 0.1).toFixed(2)),
                    )
                  }
                  style={[styles.stepBtn, { backgroundColor: palette.surface }]}
                >
                  <Text style={{ color: palette.text }}>行-</Text>
                </TouchableOpacity>
                <Text style={{ color: palette.text, fontSize: 12 }}>
                  {lineHeight.toFixed(2)}
                </Text>
                <TouchableOpacity
                  onPress={() =>
                    setPreference(
                      'reader.lineHeight',
                      Number(Math.min(2.4, lineHeight + 0.1).toFixed(2)),
                    )
                  }
                  style={[styles.stepBtn, { backgroundColor: palette.surface }]}
                >
                  <Text style={{ color: palette.text }}>行+</Text>
                </TouchableOpacity>
              </View>
            </View>

            {!einkEnabled && (
              <View style={styles.hudRow}>
                {THEME_LABELS.map(t => {
                  const active = preferences['reader.theme'] === t.key;
                  return (
                    <TouchableOpacity
                      key={t.key}
                      onPress={() => setPreference('reader.theme', t.key)}
                      style={[
                        styles.smallPill,
                        {
                          backgroundColor: active
                            ? palette.accent
                            : palette.surface,
                        },
                      ]}
                    >
                      <Text
                        style={{
                          color: active ? '#FFFFFF' : palette.text,
                          fontSize: 12,
                          fontWeight: '600',
                        }}
                      >
                        {t.label}
                      </Text>
                    </TouchableOpacity>
                  );
                })}
              </View>
            )}
          </View>
        </View>
      )}

      <Modal
        visible={catalogOpen}
        animationType={einkEnabled ? 'none' : 'slide'}
        onRequestClose={() => setCatalogOpen(false)}
      >
        <View
          style={[
            styles.modalRoot,
            { backgroundColor: palette.bg, paddingTop: topInset },
          ]}
        >
          <View
            style={[styles.modalHeader, { borderBottomColor: palette.border }]}
          >
            <Text style={[styles.modalTitle, { color: palette.text }]}>
              目录（{chapters.length}）
            </Text>
            <TouchableOpacity onPress={() => setCatalogOpen(false)}>
              <Text style={{ color: palette.accent, fontSize: 15 }}>关闭</Text>
            </TouchableOpacity>
          </View>
          <FlatList
            data={chapters}
            keyExtractor={item => String(item.id)}
            renderItem={({ item }) => {
              const active = item.id === chapterID;
              return (
                <TouchableOpacity
                  onPress={() => {
                    setCatalogOpen(false);
                    setHudVisible(false);
                    setChapterID(item.id);
                  }}
                  style={[
                    styles.catRow,
                    { borderBottomColor: palette.border },
                  ]}
                >
                  <Text
                    numberOfLines={1}
                    style={{
                      flex: 1,
                      fontSize: 14,
                      color: active ? palette.accent : palette.text,
                      fontWeight: active ? '700' : '400',
                    }}
                  >
                    {item.title}
                  </Text>
                  {item.isCached && (
                    <Text
                      style={{ fontSize: 11, color: palette.pillGreenText }}
                    >
                      已缓存
                    </Text>
                  )}
                </TouchableOpacity>
              );
            }}
          />
        </View>
      </Modal>

      <Modal
        visible={Boolean(previewUri)}
        transparent={false}
        animationType={einkEnabled ? 'none' : 'fade'}
        onRequestClose={() => setPreviewUri(null)}
      >
        <View style={styles.previewModal}>
          {!!previewUri && (
            <ShijuanZoomImage
              uri={previewUri}
              zoomEnabled
              fillWidth={false}
              style={StyleSheet.absoluteFill}
            />
          )}
          <TouchableOpacity
            onPress={() => setPreviewUri(null)}
            style={[styles.previewCloseBtn, { top: topInset + 8 }]}
          >
            <Text style={styles.previewCloseText}>关闭插图</Text>
          </TouchableOpacity>
        </View>
      </Modal>
    </View>
  );
};

const styles = StyleSheet.create({
  container: { flex: 1 },
  readerArea: { flex: 1 },
  centerBox: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 24,
    gap: 14,
  },
  statusMsg: { fontSize: 15, textAlign: 'center', lineHeight: 22 },
  errorActions: { flexDirection: 'row', gap: 10, flexWrap: 'wrap' },
  btnPill: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 10 },
  btnPillText: { color: '#FFFFFF', fontSize: 13, fontWeight: '600' },
  scrollContent: { paddingHorizontal: 22, paddingVertical: 14, gap: 14 },
  scrollChapterTitle: {
    fontSize: 21,
    fontWeight: '700',
    marginBottom: 14,
  },
  inlineImageWrap: { marginVertical: 10, alignItems: 'center' },
  inlineImage: { width: '100%' },
  scrollChapterFooter: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginTop: 28,
    marginBottom: 20,
    gap: 12,
  },
  footerTurnBtn: {
    flex: 1,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 10,
    paddingVertical: 11,
    alignItems: 'center',
  },
  sliceImageContainer: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 10,
  },
  sliceImage: { width: '100%', maxHeight: '88%' },
  zoomBadge: { paddingHorizontal: 12, paddingVertical: 6, borderRadius: 14 },
  bottomStrip: {
    position: 'absolute',
    left: 18,
    right: 18,
    bottom: 0,
    alignItems: 'flex-start',
  },
  bottomStripText: { fontSize: 11 },
  hudTop: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingBottom: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
  hudBack: { paddingVertical: 4 },
  hudBtnText: { fontSize: 14, fontWeight: '600' },
  hudTitle: { flex: 1, fontSize: 15, fontWeight: '700', textAlign: 'center' },
  hudTopActions: { flexDirection: 'row', gap: 12 },
  ttsBar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  ttsBarActions: { flexDirection: 'row', gap: 14 },
  hudDismissArea: { flex: 1 },
  hudBottom: {
    paddingHorizontal: 16,
    paddingTop: 12,
    borderTopWidth: StyleSheet.hairlineWidth,
    gap: 12,
  },
  hudRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  ctrlPill: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 8 },
  ctrlText: { fontSize: 13, fontWeight: '600' },
  chapCounter: { fontSize: 12, fontWeight: '600' },
  smallPill: {
    flex: 1,
    paddingVertical: 7,
    borderRadius: 8,
    alignItems: 'center',
  },
  stepperGroup: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  stepBtn: { paddingHorizontal: 12, paddingVertical: 6, borderRadius: 8 },
  modalRoot: { flex: 1 },
  modalHeader: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  modalTitle: { fontSize: 16, fontWeight: '700' },
  catRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
  previewModal: { flex: 1, backgroundColor: '#000000' },
  previewCloseBtn: {
    position: 'absolute',
    right: 16,
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: 16,
    backgroundColor: 'rgba(28,28,30,0.8)',
  },
  previewCloseText: { color: '#FFFFFF', fontSize: 13, fontWeight: '600' },
});
