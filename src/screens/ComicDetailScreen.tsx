import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import { CachedImage } from '../components/CachedImage';
import { useApp } from '../context/AppContext';
import { callBridge } from '../native/bridge';
import type {
  ComicDetailPayload,
  ComicEpisode,
  ComicItem,
} from '../types/shijuan';

interface Props {
  comic: ComicItem;
}

export const ComicDetailScreen: React.FC<Props> = ({ comic: initialComic }) => {
  const {
    palette,
    comicShelf,
    setComicShelf,
    comicCacheProgress,
    pushRoute,
    popRoute,
    showToast,
    safeInsets,
  } = useApp();

  const [comic, setComic] = useState<ComicItem>(initialComic);
  const [chapters, setChapters] = useState<ComicEpisode[]>([]);
  const [lastChapterUrl, setLastChapterUrl] = useState<string | null>(null);
  const [offlineNote, setOfflineNote] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [reversed, setReversed] = useState(false);
  const [caching, setCaching] = useState(false);

  const isShelved = useMemo(
    () => comicShelf.some(c => c.id === comic.id),
    [comicShelf, comic.id],
  );
  const cacheProg = comicCacheProgress[comic.url];

  const loadDetail = useCallback(async () => {
    setLoading(true);
    setOfflineNote(null);
    try {
      const res = await callBridge<ComicDetailPayload>('getComicDetail', {
        comic: initialComic,
      });
      setComic(res.comic);
      setChapters(res.chapters ?? []);
      setLastChapterUrl(res.lastChapterUrl ?? null);
      if (res.isOffline) {
        setOfflineNote(res.offlineNote || '离线模式 · 本地缓存目录');
      }
    } catch (err: any) {
      showToast(err?.message || '获取漫画详情失败');
    } finally {
      setLoading(false);
    }
  }, [initialComic, showToast]);

  useEffect(() => {
    loadDetail();
  }, [loadDetail]);

  const orderedChapters = useMemo(
    () => (reversed ? [...chapters].reverse() : chapters),
    [chapters, reversed],
  );

  const toggleShelf = async () => {
    try {
      const res = await callBridge<{
        comicShelf: ComicItem[];
        isShelved: boolean;
      }>('setComicShelved', {
        comic,
        shelved: !isShelved,
        chapters,
      });
      if (Array.isArray(res?.comicShelf)) {
        setComicShelf(res.comicShelf);
      }
      showToast(res.isShelved ? '已收藏漫画' : '已取消收藏');
    } catch (err: any) {
      showToast(err?.message || '操作失败');
    }
  };

  const cacheAllUncached = async () => {
    if (caching || chapters.length === 0) {
      return;
    }
    const targets = chapters.filter(ch => !ch.isCached);
    if (targets.length === 0) {
      showToast('所有章节均已缓存');
      return;
    }
    setCaching(true);
    try {
      const res = await callBridge<{
        error?: string | null;
        cachedUrls: string[];
      }>('cacheComicEpisodes', {
        comic,
        episodes: targets,
        allChapters: chapters,
      });
      const cachedSet = new Set(res.cachedUrls ?? []);
      setChapters(prev =>
        prev.map(ch => ({ ...ch, isCached: cachedSet.has(ch.url) })),
      );
      if (res.error) {
        showToast(res.error);
      } else {
        showToast('漫画章节缓存完成');
      }
    } catch (err: any) {
      showToast(err?.message || '缓存漫画失败');
    } finally {
      setCaching(false);
    }
  };

  const removeAllCached = async () => {
    try {
      const urls = chapters.filter(c => c.isCached).map(c => c.url);
      if (urls.length === 0) {
        return;
      }
      const res = await callBridge<{ cachedUrls: string[] }>(
        'removeCachedComicEpisodes',
        { comicUrl: comic.url, episodeUrls: urls },
      );
      const cachedSet = new Set(res.cachedUrls ?? []);
      setChapters(prev =>
        prev.map(ch => ({ ...ch, isCached: cachedSet.has(ch.url) })),
      );
      showToast('已清除本作离线缓存');
    } catch (err: any) {
      showToast(err?.message || '清除失败');
    }
  };

  const openEpisode = (ep?: ComicEpisode) => {
    if (chapters.length === 0) {
      showToast('暂无可阅读章节');
      return;
    }
    let idx = 0;
    if (ep) {
      idx = Math.max(0, chapters.findIndex(c => c.url === ep.url));
    } else if (lastChapterUrl) {
      const matched = chapters.findIndex(c => c.url === lastChapterUrl);
      if (matched >= 0) {
        idx = matched;
      }
    }
    pushRoute({
      name: 'comicReader',
      comic,
      chapters,
      episodeIndex: idx,
    });
  };

  const cachedCount = chapters.filter(c => c.isCached).length;

  return (
    <View style={[styles.container, { backgroundColor: palette.bg }]}>
      <View
        style={[
          styles.navBar,
          {
            paddingTop: Math.max(10, safeInsets.top),
            borderBottomColor: palette.border,
          },
        ]}
      >
        <TouchableOpacity onPress={popRoute} style={styles.backBtn}>
          <Text style={[styles.backText, { color: palette.accent }]}>
            ‹ 返回
          </Text>
        </TouchableOpacity>
        <Text
          numberOfLines={1}
          style={[styles.navTitle, { color: palette.text }]}
        >
          {comic.title}
        </Text>
        <TouchableOpacity onPress={loadDetail}>
          <Text style={[styles.navLink, { color: palette.accent }]}>刷新</Text>
        </TouchableOpacity>
      </View>

      <FlatList
        data={orderedChapters}
        keyExtractor={item => item.url}
        contentContainerStyle={{
          paddingBottom: Math.max(24, safeInsets.bottom + 14),
        }}
        ListHeaderComponent={
          <View style={styles.headerSection}>
            {offlineNote && (
              <View
                style={[
                  styles.offlineNote,
                  { backgroundColor: palette.orangeBanner },
                ]}
              >
                <Text style={{ fontSize: 12, color: palette.text }}>
                  {offlineNote}
                </Text>
              </View>
            )}

            <View
              style={[
                styles.heroCard,
                { backgroundColor: palette.card, borderColor: palette.border },
              ]}
            >
              <CachedImage
                url={comic.coverURL}
                isJM={comic.isJM}
                title={comic.title}
                style={styles.cover}
              />
              <View style={styles.heroInfo}>
                <Text style={[styles.title, { color: palette.text }]}>
                  {comic.title}
                </Text>
                {!!comic.author && (
                  <Text
                    style={[styles.meta, { color: palette.secondaryText }]}
                  >
                    作者：{comic.author}
                  </Text>
                )}
                <Text style={[styles.meta, { color: palette.secondaryText }]}>
                  来源：{comic.sourceName}
                </Text>
                <Text style={[styles.meta, { color: palette.secondaryText }]}>
                  共 {chapters.length} 话 · 已缓存 {cachedCount} 话
                </Text>
              </View>
            </View>

            {!!comic.summary && (
              <Text
                style={[styles.summary, { color: palette.secondaryText }]}
              >
                {comic.summary}
              </Text>
            )}

            <View style={styles.actionRow}>
              <TouchableOpacity
                onPress={() => openEpisode()}
                style={[styles.primaryBtn, { backgroundColor: palette.accent }]}
              >
                <Text style={styles.primaryBtnText}>
                  {lastChapterUrl ? '继续阅读' : '开始阅读'}
                </Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={toggleShelf}
                style={[
                  styles.secBtn,
                  {
                    backgroundColor: isShelved
                      ? palette.pillGreenBg
                      : palette.card,
                    borderColor: palette.border,
                  },
                ]}
              >
                <Text
                  style={[
                    styles.secBtnText,
                    {
                      color: isShelved ? palette.pillGreenText : palette.text,
                    },
                  ]}
                >
                  {isShelved ? '已收藏' : '加入收藏'}
                </Text>
              </TouchableOpacity>
            </View>

            <View style={styles.actionRow}>
              <TouchableOpacity
                onPress={cacheAllUncached}
                disabled={caching || chapters.length === 0}
                style={[
                  styles.secBtn,
                  {
                    backgroundColor: palette.card,
                    borderColor: palette.border,
                  },
                ]}
              >
                <Text style={[styles.secBtnText, { color: palette.accent }]}>
                  {caching ? '下载缓存中…' : '缓存全部未下载话'}
                </Text>
              </TouchableOpacity>
              {cachedCount > 0 && !caching && (
                <TouchableOpacity
                  onPress={removeAllCached}
                  style={[
                    styles.secBtn,
                    {
                      backgroundColor: palette.card,
                      borderColor: palette.border,
                    },
                  ]}
                >
                  <Text style={[styles.secBtnText, { color: palette.danger }]}>
                    清除缓存
                  </Text>
                </TouchableOpacity>
              )}
            </View>

            {caching && cacheProg && cacheProg.total > 0 && (
              <View
                style={[
                  styles.progressBox,
                  { backgroundColor: palette.pillAccentBg },
                ]}
              >
                <Text style={{ fontSize: 12, color: palette.accent }}>
                  正在缓存漫画图片：{cacheProg.done} / {cacheProg.total}
                </Text>
              </View>
            )}

            <View
              style={[styles.dirHeader, { borderBottomColor: palette.border }]}
            >
              <Text style={[styles.dirTitle, { color: palette.text }]}>
                章节列表（{chapters.length}）
              </Text>
              <View style={styles.dirRight}>
                {loading && <ActivityIndicator size="small" />}
                <TouchableOpacity onPress={() => setReversed(r => !r)}>
                  <Text style={[styles.navLink, { color: palette.accent }]}>
                    {reversed ? '正序' : '倒序'}
                  </Text>
                </TouchableOpacity>
              </View>
            </View>
          </View>
        }
        renderItem={({ item }) => {
          const isLast = item.url === lastChapterUrl;
          return (
            <TouchableOpacity
              onPress={() => openEpisode(item)}
              style={[styles.epRow, { borderBottomColor: palette.border }]}
            >
              <Text
                numberOfLines={1}
                style={{
                  flex: 1,
                  fontSize: 14,
                  color: isLast ? palette.accent : palette.text,
                  fontWeight: isLast ? '700' : '400',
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
  );
};

const styles = StyleSheet.create({
  container: { flex: 1 },
  navBar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingBottom: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  backBtn: { paddingVertical: 4, paddingRight: 8 },
  backText: { fontSize: 16, fontWeight: '600' },
  navTitle: { flex: 1, fontSize: 16, fontWeight: '700', textAlign: 'center' },
  navLink: { fontSize: 13, fontWeight: '600' },
  headerSection: { padding: 14, gap: 12 },
  offlineNote: { padding: 10, borderRadius: 10 },
  heroCard: {
    flexDirection: 'row',
    gap: 14,
    padding: 12,
    borderRadius: 12,
    borderWidth: StyleSheet.hairlineWidth,
  },
  cover: { width: 82 },
  heroInfo: { flex: 1, justifyContent: 'center', gap: 5 },
  title: { fontSize: 18, fontWeight: '800' },
  meta: { fontSize: 13 },
  summary: { fontSize: 13, lineHeight: 20 },
  actionRow: { flexDirection: 'row', gap: 10 },
  primaryBtn: {
    flex: 1,
    paddingVertical: 11,
    borderRadius: 10,
    alignItems: 'center',
  },
  primaryBtnText: { color: '#FFFFFF', fontSize: 15, fontWeight: '700' },
  secBtn: {
    flex: 1,
    paddingVertical: 10,
    borderRadius: 10,
    borderWidth: StyleSheet.hairlineWidth,
    alignItems: 'center',
  },
  secBtnText: { fontSize: 14, fontWeight: '600' },
  progressBox: { padding: 10, borderRadius: 8 },
  dirHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingBottom: 8,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  dirTitle: { fontSize: 15, fontWeight: '700' },
  dirRight: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  epRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
});
