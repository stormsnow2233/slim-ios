import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  Modal,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
  type LayoutChangeEvent,
} from 'react-native';
import { StepHapticSlider } from '../components/StepHapticSlider';
import { useApp } from '../context/AppContext';
import { callBridge } from '../native/bridge';
import { ShijuanCurlPager, ShijuanZoomImage } from '../native/NativeViews';
import type {
  ComicEpisode,
  ComicItem,
  ComicPageListPayload,
  PageTurnMode,
} from '../types/shijuan';

interface Props {
  comic: ComicItem;
  chapters: ComicEpisode[];
  initialEpisodeIndex: number;
}

const COMIC_MODES: Array<{ key: PageTurnMode; label: string }> = [
  { key: 'scroll', label: '条漫' },
  { key: 'slide', label: '平移' },
  { key: 'manga', label: '日漫右翻' },
  { key: 'curl', label: '仿真翻书' },
];

export const ComicReaderScreen: React.FC<Props> = ({
  comic,
  chapters,
  initialEpisodeIndex,
}) => {
  const {
    palette,
    preferences,
    setPreference,
    setInReader,
    popRoute,
    safeInsets,
    showToast,
  } = useApp();

  const [episodeIndex, setEpisodeIndex] = useState(initialEpisodeIndex);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [images, setImages] = useState<string[]>([]);
  const [referer, setReferer] = useState('');
  const [isJM, setIsJM] = useState(comic.isJM);
  const [currentPage, setCurrentPage] = useState(0);
  const [hudVisible, setHudVisible] = useState(false);
  const [episodesOpen, setEpisodesOpen] = useState(false);
  const [viewport, setViewport] = useState({ width: 0, height: 0 });

  const listRef = useRef<FlatList<string>>(null);

  const readerMode = preferences['comic.reader.mode'];
  const zoomEnabled = preferences['comic.reader.zoom'];
  const einkEnabled = preferences['eink.enabled'];

  const currentEpisode = chapters[episodeIndex] ?? null;
  const prevEpisode = episodeIndex > 0 ? chapters[episodeIndex - 1] : null;
  const nextEpisode =
    episodeIndex + 1 < chapters.length ? chapters[episodeIndex + 1] : null;

  useEffect(() => {
    setInReader(true);
    return () => {
      setInReader(false);
    };
  }, [setInReader]);

  const loadEpisode = useCallback(
    async (idx: number, startAtLastPage = false) => {
      const ep = chapters[idx];
      if (!ep) {
        return;
      }
      setLoading(true);
      setErrorMsg(null);
      try {
        const res = await callBridge<ComicPageListPayload>('getComicPages', {
          comic,
          episodeTitle: ep.title,
          episodeUrl: ep.url,
        });
        const list = res.images ?? [];
        const initPage = startAtLastPage
          ? Math.max(0, list.length - 1)
          : Math.min(Math.max(0, res.savedPage ?? 0), Math.max(0, list.length - 1));
        setImages(list);
        setReferer(res.referer ?? '');
        setIsJM(Boolean(res.isJM));
        setCurrentPage(initPage);
        if (readerMode !== 'curl' && initPage > 0) {
          requestAnimationFrame(() => {
            listRef.current?.scrollToIndex({
              index: initPage,
              animated: false,
            });
          });
        }
      } catch (err: any) {
        setErrorMsg(err?.message || '加载漫画面页失败');
        setImages([]);
      } finally {
        setLoading(false);
      }
    },
    [chapters, comic, readerMode],
  );

  useEffect(() => {
    loadEpisode(episodeIndex);
  }, [episodeIndex, loadEpisode]);

  const persistProgress = useCallback(
    (page: number) => {
      if (!currentEpisode) {
        return;
      }
      callBridge('saveComicProgress', {
        comicUrl: comic.url,
        episodeUrl: currentEpisode.url,
        page,
      }).catch(() => {});
    },
    [comic.url, currentEpisode],
  );

  const jumpToPage = useCallback(
    (page: number) => {
      const clamped = Math.min(Math.max(0, page), Math.max(0, images.length - 1));
      setCurrentPage(clamped);
      persistProgress(clamped);
      if (readerMode !== 'curl') {
        listRef.current?.scrollToIndex({
          index: clamped,
          animated: !einkEnabled,
        });
      }
    },
    [images.length, persistProgress, readerMode, einkEnabled],
  );

  const goPrevEpisode = useCallback(() => {
    if (!prevEpisode) {
      showToast('已经是第一话');
      return;
    }
    setEpisodeIndex(episodeIndex - 1);
  }, [prevEpisode, episodeIndex, showToast]);

  const goNextEpisode = useCallback(() => {
    if (!nextEpisode) {
      showToast('已经是最新话');
      return;
    }
    setEpisodeIndex(episodeIndex + 1);
  }, [nextEpisode, episodeIndex, showToast]);

  const onViewportLayout = (e: LayoutChangeEvent) => {
    const { width, height } = e.nativeEvent.layout;
    if (
      Math.abs(width - viewport.width) > 1 ||
      Math.abs(height - viewport.height) > 1
    ) {
      setViewport({ width, height });
    }
  };

  const viewabilityConfig = useMemo(
    () => ({ itemVisiblePercentThreshold: 50 }),
    [],
  );

  const onViewableItemsChanged = useRef(
    ({ viewableItems }: { viewableItems: Array<{ index: number | null }> }) => {
      const first = viewableItems.find(v => v.index != null);
      if (first && first.index != null) {
        setCurrentPage(first.index);
        persistProgress(first.index);
      }
    },
  ).current;

  const readerBg = einkEnabled ? palette.bg : '#000000';
  const readerFg = einkEnabled ? palette.text : '#FFFFFF';
  const topInset = Math.max(12, safeInsets.top);
  const bottomInset = Math.max(12, safeInsets.bottom);

  return (
    <View
      style={[styles.container, { backgroundColor: readerBg }]}
      onLayout={onViewportLayout}
    >
      {loading ? (
        <View style={styles.centerBox}>
          <ActivityIndicator size="large" color={palette.accent} />
          <Text style={{ color: readerFg, fontSize: 14 }}>正在加载漫画面页…</Text>
        </View>
      ) : errorMsg || images.length === 0 ? (
        <View style={styles.centerBox}>
          <Text style={{ color: readerFg, fontSize: 14, textAlign: 'center' }}>
            {errorMsg || '本章未解析到漫画图片'}
          </Text>
          <View style={styles.errRow}>
            <TouchableOpacity
              onPress={() => loadEpisode(episodeIndex)}
              style={[styles.pillBtn, { backgroundColor: palette.accent }]}
            >
              <Text style={styles.pillText}>重试</Text>
            </TouchableOpacity>
            <TouchableOpacity
              onPress={popRoute}
              style={[styles.pillBtn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.pillText, { color: palette.text }]}>
                返回
              </Text>
            </TouchableOpacity>
          </View>
        </View>
      ) : readerMode === 'curl' ? (
        viewport.width > 0 &&
        viewport.height > 0 && (
          <ShijuanCurlPager
            style={StyleSheet.absoluteFill}
            pages={images.map(uri => ({ kind: 'image', uri }))}
            currentPage={currentPage}
            paperColorHex={readerBg}
            textColorHex={readerFg}
            isComic
            isJM={isJM}
            referer={referer}
            hasNextBoundary={Boolean(nextEpisode)}
            nextBoundaryTitle={nextEpisode?.title ?? ''}
            onPageChanged={e => {
              const p = e.nativeEvent.page;
              setCurrentPage(p);
              persistProgress(p);
            }}
            onBoundaryReached={e => {
              if (e.nativeEvent.delta < 0) {
                goPrevEpisode();
              } else {
                goNextEpisode();
              }
            }}
            onCenterTap={() => setHudVisible(v => !v)}
          />
        )
      ) : readerMode === 'scroll' ? (
        viewport.width > 0 && (
          <FlatList
            ref={listRef}
            data={images}
            keyExtractor={(uri, idx) => `${episodeIndex}-${idx}-${uri}`}
            showsVerticalScrollIndicator={false}
            viewabilityConfig={viewabilityConfig}
            onViewableItemsChanged={onViewableItemsChanged}
            onScrollToIndexFailed={() => {}}
            renderItem={({ item }) => (
              <View
                style={{
                  width: viewport.width,
                  height: Math.round(viewport.width * 1.45),
                }}
              >
                <ShijuanZoomImage
                  uri={item}
                  referer={referer}
                  isJM={isJM}
                  zoomEnabled={zoomEnabled}
                  fillWidth
                  style={StyleSheet.absoluteFill}
                />
              </View>
            )}
            ListFooterComponent={
              <View style={[styles.scrollFooter, { paddingBottom: bottomInset + 20 }]}>
                <TouchableOpacity
                  onPress={goPrevEpisode}
                  style={[styles.navFootBtn, { borderColor: palette.border }]}
                >
                  <Text style={{ color: readerFg }}>上一话</Text>
                </TouchableOpacity>
                <TouchableOpacity
                  onPress={goNextEpisode}
                  style={[styles.navFootBtn, { borderColor: palette.border }]}
                >
                  <Text style={{ color: readerFg }}>下一话</Text>
                </TouchableOpacity>
              </View>
            }
          />
        )
      ) : (
        viewport.width > 0 &&
        viewport.height > 0 && (
          <FlatList
            ref={listRef}
            data={images}
            keyExtractor={(uri, idx) => `${episodeIndex}-${idx}-${uri}`}
            horizontal
            pagingEnabled
            inverted={readerMode === 'manga'}
            showsHorizontalScrollIndicator={false}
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
                Math.max(0, images.length - 1),
              );
              setCurrentPage(clamped);
              persistProgress(clamped);
            }}
            renderItem={({ item }) => (
              <View style={{ width: viewport.width, height: viewport.height }}>
                <ShijuanZoomImage
                  uri={item}
                  referer={referer}
                  isJM={isJM}
                  zoomEnabled={zoomEnabled}
                  fillWidth={false}
                  style={StyleSheet.absoluteFill}
                />
              </View>
            )}
          />
        )
      )}

      {!hudVisible && images.length > 0 && (
        <View
          style={[
            styles.floatingControls,
            { bottom: bottomInset + 6, right: 14 },
          ]}
        >
          <TouchableOpacity
            onPress={() => setHudVisible(true)}
            style={styles.hudToggleFab}
          >
            <Text style={styles.hudToggleText}>
              {currentPage + 1}/{images.length} · 菜单
            </Text>
          </TouchableOpacity>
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
            <TouchableOpacity onPress={popRoute}>
              <Text style={[styles.hudBtn, { color: palette.accent }]}>
                ‹ 返回
              </Text>
            </TouchableOpacity>
            <Text
              numberOfLines={1}
              style={[styles.hudTitle, { color: palette.text }]}
            >
              {currentEpisode?.title ?? comic.title}
            </Text>
            <TouchableOpacity onPress={() => setEpisodesOpen(true)}>
              <Text style={[styles.hudBtn, { color: palette.accent }]}>
                选话
              </Text>
            </TouchableOpacity>
          </View>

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
            <StepHapticSlider
              currentPage={currentPage}
              totalPages={Math.max(1, images.length)}
              onJump={jumpToPage}
            />

            <View style={styles.hudRow}>
              <TouchableOpacity
                onPress={goPrevEpisode}
                style={[styles.ctrlPill, { backgroundColor: palette.surface }]}
              >
                <Text style={{ color: palette.text, fontSize: 13 }}>上一话</Text>
              </TouchableOpacity>
              <Text style={{ color: palette.secondaryText, fontSize: 12 }}>
                第 {episodeIndex + 1} / {chapters.length} 话
              </Text>
              <TouchableOpacity
                onPress={goNextEpisode}
                style={[styles.ctrlPill, { backgroundColor: palette.surface }]}
              >
                <Text style={{ color: palette.text, fontSize: 13 }}>下一话</Text>
              </TouchableOpacity>
            </View>

            <View style={styles.hudRow}>
              {COMIC_MODES.map(m => {
                const active = readerMode === m.key;
                return (
                  <TouchableOpacity
                    key={m.key}
                    onPress={() => setPreference('comic.reader.mode', m.key)}
                    style={[
                      styles.modeBtn,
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
              <TouchableOpacity
                onPress={() => setPreference('comic.reader.zoom', !zoomEnabled)}
                style={[
                  styles.ctrlPill,
                  {
                    backgroundColor: zoomEnabled
                      ? palette.pillAccentBg
                      : palette.surface,
                  },
                ]}
              >
                <Text
                  style={{
                    color: zoomEnabled ? palette.accent : palette.text,
                    fontSize: 12,
                  }}
                >
                  双击/捏合缩放：{zoomEnabled ? '开' : '关'}
                </Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={() => setHudVisible(false)}
                style={[styles.ctrlPill, { backgroundColor: palette.surface }]}
              >
                <Text style={{ color: palette.text, fontSize: 12 }}>
                  隐藏菜单
                </Text>
              </TouchableOpacity>
            </View>
          </View>
        </View>
      )}

      <Modal
        visible={episodesOpen}
        animationType={einkEnabled ? 'none' : 'slide'}
        onRequestClose={() => setEpisodesOpen(false)}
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
              章节列表（{chapters.length}）
            </Text>
            <TouchableOpacity onPress={() => setEpisodesOpen(false)}>
              <Text style={{ color: palette.accent, fontSize: 15 }}>关闭</Text>
            </TouchableOpacity>
          </View>
          <FlatList
            data={chapters}
            keyExtractor={item => item.url}
            renderItem={({ item, index }) => {
              const active = index === episodeIndex;
              return (
                <TouchableOpacity
                  onPress={() => {
                    setEpisodesOpen(false);
                    setHudVisible(false);
                    setEpisodeIndex(index);
                  }}
                  style={[styles.epRow, { borderBottomColor: palette.border }]}
                >
                  <Text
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
                    <Text style={{ fontSize: 11, color: palette.pillGreenText }}>
                      已缓存
                    </Text>
                  )}
                </TouchableOpacity>
              );
            }}
          />
        </View>
      </Modal>
    </View>
  );
};

const styles = StyleSheet.create({
  container: { flex: 1 },
  centerBox: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 24,
    gap: 12,
  },
  errRow: { flexDirection: 'row', gap: 10 },
  pillBtn: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 10 },
  pillText: { color: '#FFFFFF', fontSize: 13, fontWeight: '600' },
  scrollFooter: {
    flexDirection: 'row',
    gap: 12,
    paddingHorizontal: 16,
    paddingTop: 18,
  },
  navFootBtn: {
    flex: 1,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 10,
    paddingVertical: 12,
    alignItems: 'center',
  },
  floatingControls: { position: 'absolute' },
  hudToggleFab: {
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: 14,
    backgroundColor: 'rgba(28,28,30,0.72)',
  },
  hudToggleText: { color: '#FFFFFF', fontSize: 12, fontWeight: '600' },
  hudTop: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingBottom: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  hudBtn: { fontSize: 15, fontWeight: '600' },
  hudTitle: { flex: 1, textAlign: 'center', fontSize: 15, fontWeight: '700' },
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
  ctrlPill: { paddingHorizontal: 12, paddingVertical: 8, borderRadius: 8 },
  modeBtn: {
    flex: 1,
    paddingVertical: 7,
    borderRadius: 8,
    alignItems: 'center',
  },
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
  epRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
});
