import React, { useEffect, useMemo, useState } from 'react';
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
import type { Book, Chapter } from '../types/shijuan';

interface Props {
  bookID: string;
}

export const BookDetailScreen: React.FC<Props> = ({ bookID }) => {
  const {
    palette,
    books,
    upsertBook,
    pushRoute,
    popRoute,
    novelCacheProgress,
    showToast,
    safeInsets,
  } = useApp();

  const book = useMemo(
    () => books.find(b => b.id === bookID) ?? null,
    [books, bookID],
  );
  const [loading, setLoading] = useState(false);
  const [reversed, setReversed] = useState(false);
  const [caching, setCaching] = useState(false);
  const [cachePaused, setCachePaused] = useState(false);

  const progress = novelCacheProgress[bookID];

  useEffect(() => {
    let alive = true;
    (async () => {
      setLoading(true);
      try {
        const latest = await callBridge<Book>('getBookDetail', { bookID });
        if (!alive) {
          return;
        }
        upsertBook(latest);
        if (latest.chapters.length === 0 && !latest.isImported && latest.sourceURL) {
          const loaded = await callBridge<Book>('loadBookDetail', {
            bookID,
            forceRefresh: false,
          });
          if (alive) {
            upsertBook(loaded);
          }
        }
      } catch (err: any) {
        if (alive) {
          showToast(err?.message || '拉取目录失败');
        }
      } finally {
        if (alive) {
          setLoading(false);
        }
      }
    })();
    return () => {
      alive = false;
    };
  }, [bookID, upsertBook, showToast]);

  const orderedChapters = useMemo(() => {
    const list = book?.chapters ?? [];
    return reversed ? [...list].reverse() : list;
  }, [book?.chapters, reversed]);

  const refreshDirectory = async () => {
    setLoading(true);
    try {
      const updated = await callBridge<Book>('loadBookDetail', {
        bookID,
        forceRefresh: true,
      });
      upsertBook(updated);
      showToast('目录已刷新');
    } catch (err: any) {
      showToast(err?.message || '刷新目录失败');
    } finally {
      setLoading(false);
    }
  };

  const toggleShelf = async () => {
    if (!book) {
      return;
    }
    try {
      const updated = await callBridge<Book>('setBookShelved', {
        bookID: book.id,
        shelved: !book.onShelf,
      });
      upsertBook(updated);
      showToast(updated.onShelf ? '已加入书架' : '已移出书架');
    } catch (err: any) {
      showToast(err?.message || '操作失败');
    }
  };

  const handleCacheAll = async () => {
    if (!book || caching) {
      return;
    }
    setCaching(true);
    setCachePaused(false);
    try {
      const res = await callBridge<{
        error?: string | null;
        isPaused: boolean;
        book?: Book | null;
      }>('updateAndCacheBook', { bookID: book.id });
      if (res.book) {
        upsertBook(res.book);
      }
      setCachePaused(Boolean(res.isPaused));
      if (res.error) {
        showToast(res.error);
      } else {
        showToast('缓存任务完成');
      }
    } catch (err: any) {
      showToast(err?.message || '缓存失败');
    } finally {
      setCaching(false);
    }
  };

  const togglePauseCache = async () => {
    try {
      const res = await callBridge<{ isPaused: boolean }>(
        cachePaused ? 'resumeNovelCache' : 'pauseNovelCache',
      );
      setCachePaused(Boolean(res.isPaused));
    } catch {
      // Ignore
    }
  };

  const clearCachedBookChapters = async () => {
    if (!book) {
      return;
    }
    try {
      const updated = await callBridge<Book | null>('removeCachedNovelChapters', {
        bookID: book.id,
        chapterIDs: [],
      });
      if (updated) {
        upsertBook(updated);
      }
      showToast('已清除本书缓存章节');
    } catch (err: any) {
      showToast(err?.message || '清除失败');
    }
  };

  const handleExportTxt = async () => {
    if (!book) {
      return;
    }
    try {
      await callBridge('exportBookTxt', { bookID: book.id });
    } catch (err: any) {
      showToast(err?.message || '导出失败');
    }
  };

  const openChapter = (chapter?: Chapter) => {
    if (!book) {
      return;
    }
    const targetId =
      chapter?.id ?? book.currentChapterID ?? book.chapters[0]?.id;
    pushRoute({
      name: 'novelReader',
      bookID: book.id,
      chapterID: targetId,
    });
  };

  if (!book) {
    return (
      <View
        style={[
          styles.centerPage,
          { backgroundColor: palette.bg, paddingTop: safeInsets.top },
        ]}
      >
        <ActivityIndicator size="large" color={palette.accent} />
        <TouchableOpacity onPress={popRoute} style={{ marginTop: 16 }}>
          <Text style={{ color: palette.accent, fontSize: 15 }}>返回</Text>
        </TouchableOpacity>
      </View>
    );
  }

  return (
    <View style={[styles.container, { backgroundColor: palette.bg }]}>
      <View
        style={[
          styles.navBar,
          {
            paddingTop: Math.max(10, safeInsets.top),
            borderBottomColor: palette.border,
            backgroundColor: palette.bg,
          },
        ]}
      >
        <TouchableOpacity onPress={popRoute} style={styles.backBtn}>
          <Text style={[styles.backText, { color: palette.accent }]}>‹ 返回</Text>
        </TouchableOpacity>
        <Text
          numberOfLines={1}
          style={[styles.navTitle, { color: palette.text }]}
        >
          {book.title}
        </Text>
        <View style={styles.navRight}>
          <TouchableOpacity onPress={refreshDirectory}>
            <Text style={[styles.navLink, { color: palette.accent }]}>
              刷新目录
            </Text>
          </TouchableOpacity>
          <TouchableOpacity onPress={handleExportTxt}>
            <Text style={[styles.navLink, { color: palette.accent }]}>导出</Text>
          </TouchableOpacity>
        </View>
      </View>

      <FlatList
        data={orderedChapters}
        keyExtractor={item => String(item.id)}
        contentContainerStyle={{
          paddingBottom: Math.max(24, safeInsets.bottom + 14),
        }}
        ListHeaderComponent={
          <View style={styles.headerSection}>
            <View
              style={[
                styles.heroCard,
                { backgroundColor: palette.card, borderColor: palette.border },
              ]}
            >
              <CachedImage
                url={book.coverURL}
                title={book.title}
                style={styles.cover}
              />
              <View style={styles.heroInfo}>
                <Text style={[styles.bookTitle, { color: palette.text }]}>
                  {book.title}
                </Text>
                <Text
                  style={[styles.bookMeta, { color: palette.secondaryText }]}
                >
                  {book.author || '佚名'} · {book.sourceName}
                </Text>
                <Text
                  style={[styles.bookMeta, { color: palette.secondaryText }]}
                >
                  共 {book.chapterCount} 章 · 已缓存 {book.cachedCount} 章
                </Text>
              </View>
            </View>

            {!!book.intro && (
              <Text
                style={[styles.introText, { color: palette.secondaryText }]}
              >
                {book.intro}
              </Text>
            )}

            <View style={styles.actionRow}>
              <TouchableOpacity
                onPress={() => openChapter()}
                style={[
                  styles.primaryBtn,
                  { backgroundColor: palette.accent },
                ]}
              >
                <Text style={styles.primaryBtnText}>
                  {book.currentChapterID != null ? '继续阅读' : '开始阅读'}
                </Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={toggleShelf}
                style={[
                  styles.secBtn,
                  {
                    backgroundColor: book.onShelf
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
                      color: book.onShelf
                        ? palette.pillGreenText
                        : palette.text,
                    },
                  ]}
                >
                  {book.onShelf ? '已在书架' : '加入书架'}
                </Text>
              </TouchableOpacity>
            </View>

            {!book.isImported && (
              <View style={styles.actionRow}>
                <TouchableOpacity
                  onPress={handleCacheAll}
                  disabled={caching}
                  style={[
                    styles.secBtn,
                    {
                      backgroundColor: palette.card,
                      borderColor: palette.border,
                    },
                  ]}
                >
                  <Text style={[styles.secBtnText, { color: palette.accent }]}>
                    {caching ? '缓存中…' : '更新并全本缓存'}
                  </Text>
                </TouchableOpacity>
                {caching && (
                  <TouchableOpacity
                    onPress={togglePauseCache}
                    style={[
                      styles.secBtn,
                      {
                        backgroundColor: palette.card,
                        borderColor: palette.border,
                      },
                    ]}
                  >
                    <Text style={[styles.secBtnText, { color: palette.text }]}>
                      {cachePaused ? '恢复' : '暂停'}
                    </Text>
                  </TouchableOpacity>
                )}
                {book.cachedCount > 0 && !caching && (
                  <TouchableOpacity
                    onPress={clearCachedBookChapters}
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
            )}

            {progress && progress.total > 0 && caching && (
              <View
                style={[
                  styles.progressBox,
                  { backgroundColor: palette.pillAccentBg },
                ]}
              >
                <Text style={[styles.progressText, { color: palette.accent }]}>
                  正在缓存：{progress.done} / {progress.total}
                </Text>
              </View>
            )}

            <View
              style={[styles.dirHeader, { borderBottomColor: palette.border }]}
            >
              <Text style={[styles.dirTitle, { color: palette.text }]}>
                目录（{book.chapters.length}）
              </Text>
              <View style={styles.dirRight}>
                {loading && <ActivityIndicator size="small" />}
                <TouchableOpacity onPress={() => setReversed(r => !r)}>
                  <Text style={[styles.navLink, { color: palette.accent }]}>
                    {reversed ? '切为正序' : '切为倒序'}
                  </Text>
                </TouchableOpacity>
              </View>
            </View>
          </View>
        }
        renderItem={({ item }) => {
          const isCurrent = item.id === book.currentChapterID;
          return (
            <TouchableOpacity
              onPress={() => openChapter(item)}
              style={[
                styles.chapterRow,
                { borderBottomColor: palette.border },
              ]}
            >
              <Text
                numberOfLines={1}
                style={[
                  styles.chapterTitle,
                  {
                    color: isCurrent ? palette.accent : palette.text,
                    fontWeight: isCurrent ? '700' : '400',
                  },
                ]}
              >
                {item.title}
              </Text>
              <View style={styles.chapterTags}>
                {item.isLocked && (
                  <Text style={{ fontSize: 11, color: palette.danger }}>
                    VIP/锁定
                  </Text>
                )}
                {item.isCached && (
                  <Text
                    style={{ fontSize: 11, color: palette.pillGreenText }}
                  >
                    已缓存
                  </Text>
                )}
              </View>
            </TouchableOpacity>
          );
        }}
      />
    </View>
  );
};

const styles = StyleSheet.create({
  container: { flex: 1 },
  centerPage: { flex: 1, alignItems: 'center', justifyContent: 'center' },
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
  navRight: { flexDirection: 'row', gap: 12 },
  navLink: { fontSize: 13, fontWeight: '600' },
  headerSection: { padding: 14, gap: 12 },
  heroCard: {
    flexDirection: 'row',
    gap: 14,
    padding: 12,
    borderRadius: 12,
    borderWidth: StyleSheet.hairlineWidth,
  },
  cover: { width: 82 },
  heroInfo: { flex: 1, justifyContent: 'center', gap: 6 },
  bookTitle: { fontSize: 18, fontWeight: '800' },
  bookMeta: { fontSize: 13 },
  introText: { fontSize: 13, lineHeight: 20 },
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
  progressText: { fontSize: 12, fontWeight: '600' },
  dirHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingBottom: 8,
    borderBottomWidth: StyleSheet.hairlineWidth,
    marginTop: 4,
  },
  dirTitle: { fontSize: 15, fontWeight: '700' },
  dirRight: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  chapterRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
  chapterTitle: { fontSize: 14, flex: 1 },
  chapterTags: { flexDirection: 'row', gap: 8 },
});
