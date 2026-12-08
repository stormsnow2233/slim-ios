import React, { useMemo, useState } from 'react';
import {
  Alert,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import { CachedImage } from '../components/CachedImage';
import { DrawerShell } from '../components/DrawerShell';
import { useApp } from '../context/AppContext';
import { callBridge } from '../native/bridge';
import type { Book, ComicItem } from '../types/shijuan';

export const ShelfScreen: React.FC = () => {
  const {
    palette,
    books,
    setBooks,
    upsertBook,
    comicShelf,
    setComicShelf,
    recentComics,
    preferences,
    pushRoute,
    setActiveTab,
    reloadBootstrap,
    showToast,
    safeInsets,
  } = useApp();

  const [filter, setFilter] = useState('');
  const [section, setSection] = useState<'all' | 'novel' | 'comic'>('all');
  const jmEnabled = preferences['comic.jm.enabled'];

  const q = filter.trim().toLowerCase();

  const shelvedNovels = useMemo(() => {
    const base = books
      .filter(b => b.onShelf)
      .sort((a, b) => (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0));
    if (!q) {
      return base;
    }
    return base.filter(
      b =>
        b.title.toLowerCase().includes(q) ||
        b.author.toLowerCase().includes(q) ||
        b.sourceName.toLowerCase().includes(q),
    );
  }, [books, q]);

  const recentNovels = useMemo(() => {
    const base = books
      .filter(b => !b.onShelf && (b.lastReadAt ?? 0) > 0)
      .sort((a, b) => (b.lastReadAt ?? 0) - (a.lastReadAt ?? 0))
      .slice(0, 6);
    if (!q) {
      return base;
    }
    return base.filter(
      b => b.title.toLowerCase().includes(q) || b.author.toLowerCase().includes(q),
    );
  }, [books, q]);

  const filteredComicShelf = useMemo(() => {
    const visible = comicShelf.filter(c => !c.isJM || jmEnabled);
    if (!q) {
      return visible;
    }
    return visible.filter(
      c =>
        c.title.toLowerCase().includes(q) ||
        (c.author ?? '').toLowerCase().includes(q),
    );
  }, [comicShelf, jmEnabled, q]);

  const filteredRecentComics = useMemo(() => {
    const shelfIDs = new Set(comicShelf.map(c => c.id));
    const visible = recentComics
      .filter(c => (!c.isJM || jmEnabled) && !shelfIDs.has(c.id))
      .slice(0, 8);
    if (!q) {
      return visible;
    }
    return visible.filter(c => c.title.toLowerCase().includes(q));
  }, [recentComics, comicShelf, jmEnabled, q]);

  const handleImportBook = async () => {
    try {
      const res = await callBridge<{ cancelled: boolean; books?: Book[] }>(
        'pickImportBook',
      );
      if (!res?.cancelled && Array.isArray(res?.books)) {
        setBooks(res.books);
        showToast('已导入本地书籍');
      }
    } catch (err: any) {
      showToast(err?.message || '导入失败');
    }
  };

  const openBook = (book: Book) => {
    if (book.currentChapterID != null && book.chapters.length > 0) {
      pushRoute({
        name: 'novelReader',
        bookID: book.id,
        chapterID: book.currentChapterID,
      });
    } else {
      pushRoute({ name: 'bookDetail', bookID: book.id });
    }
  };

  const confirmDeleteNovel = (book: Book) => {
    Alert.alert('书架管理', `《${book.title}》`, [
      {
        text: '查看详情与目录',
        onPress: () => pushRoute({ name: 'bookDetail', bookID: book.id }),
      },
      book.onShelf
        ? {
            text: '移出书架',
            onPress: async () => {
              try {
                const updated = await callBridge<Book>('setBookShelved', {
                  bookID: book.id,
                  shelved: false,
                });
                upsertBook(updated);
                showToast('已移出书架');
              } catch (err: any) {
                showToast(err?.message || '操作失败');
              }
            },
          }
        : {
            text: '加入书架',
            onPress: async () => {
              try {
                const updated = await callBridge<Book>('setBookShelved', {
                  bookID: book.id,
                  shelved: true,
                });
                upsertBook(updated);
                showToast('已加入书架');
              } catch (err: any) {
                showToast(err?.message || '操作失败');
              }
            },
          },
      {
        text: '彻底删除（含本地缓存）',
        style: 'destructive',
        onPress: async () => {
          try {
            const res = await callBridge<{ books: Book[] }>('deleteBook', {
              bookID: book.id,
            });
            if (Array.isArray(res?.books)) {
              setBooks(res.books);
            }
            showToast('已删除书籍');
          } catch (err: any) {
            showToast(err?.message || '删除失败');
          }
        },
      },
      { text: '取消', style: 'cancel' },
    ]);
  };

  const confirmRemoveComic = (comic: ComicItem) => {
    Alert.alert('漫画收藏', comic.title, [
      {
        text: '打开详情',
        onPress: () => pushRoute({ name: 'comicDetail', comic }),
      },
      {
        text: '取消收藏',
        style: 'destructive',
        onPress: async () => {
          try {
            const res = await callBridge<{ comicShelf: ComicItem[] }>(
              'setComicShelved',
              { comic, shelved: false },
            );
            if (Array.isArray(res?.comicShelf)) {
              setComicShelf(res.comicShelf);
            }
            showToast('已取消收藏');
          } catch (err: any) {
            showToast(err?.message || '操作失败');
          }
        },
      },
      { text: '取消', style: 'cancel' },
    ]);
  };

  const currentChapterTitle = (book: Book): string => {
    if (!book.chapters.length) {
      return book.isImported ? '本地书籍' : '点击拉取目录';
    }
    const ch =
      book.chapters.find(c => c.id === book.currentChapterID) ??
      book.chapters[0];
    return ch?.title || `第 ${book.chapters.length} 章`;
  };

  const renderNovelRow = (book: Book) => (
    <TouchableOpacity
      key={book.id}
      style={[
        styles.card,
        { backgroundColor: palette.card, borderColor: palette.border },
      ]}
      onPress={() => openBook(book)}
      onLongPress={() => confirmDeleteNovel(book)}
      activeOpacity={0.78}
    >
      <CachedImage
        url={book.coverURL}
        title={book.title}
        style={styles.cover}
      />
      <View style={styles.cardInfo}>
        <View style={styles.titleRow}>
          <Text
            numberOfLines={1}
            style={[styles.title, { color: palette.text }]}
          >
            {book.title}
          </Text>
          <TouchableOpacity
            hitSlop={8}
            onPress={() => pushRoute({ name: 'bookDetail', bookID: book.id })}
            style={[styles.detailPill, { backgroundColor: palette.surface }]}
          >
            <Text style={[styles.detailPillText, { color: palette.accent }]}>
              详情
            </Text>
          </TouchableOpacity>
        </View>
        <Text
          numberOfLines={1}
          style={[styles.meta, { color: palette.secondaryText }]}
        >
          {book.author || '佚名'} · {book.sourceName}
        </Text>
        <Text
          numberOfLines={1}
          style={[styles.progressLine, { color: palette.secondaryText }]}
        >
          读至：{currentChapterTitle(book)}
        </Text>
        <View style={styles.badgesRow}>
          {book.cachedCount > 0 && (
            <View
              style={[
                styles.badge,
                { backgroundColor: palette.pillGreenBg },
              ]}
            >
              <Text style={[styles.badgeText, { color: palette.pillGreenText }]}>
                已缓存 {book.cachedCount}/{book.chapterCount}
              </Text>
            </View>
          )}
          {book.progress > 0 && (
            <View
              style={[
                styles.badge,
                { backgroundColor: palette.pillAccentBg },
              ]}
            >
              <Text style={[styles.badgeText, { color: palette.accent }]}>
                {Math.round(book.progress * 100)}%
              </Text>
            </View>
          )}
        </View>
      </View>
    </TouchableOpacity>
  );

  const renderComicGrid = (items: ComicItem[], allowRemove: boolean) => (
    <View style={styles.comicGrid}>
      {items.map(item => (
        <TouchableOpacity
          key={item.id}
          style={styles.comicCell}
          onPress={() => pushRoute({ name: 'comicDetail', comic: item })}
          onLongPress={
            allowRemove ? () => confirmRemoveComic(item) : undefined
          }
          activeOpacity={0.8}
        >
          <CachedImage
            url={item.coverURL}
            isJM={item.isJM}
            title={item.title}
            style={styles.comicCover}
          />
          <Text
            numberOfLines={2}
            style={[styles.comicTitle, { color: palette.text }]}
          >
            {item.title}
          </Text>
          <Text
            numberOfLines={1}
            style={[styles.comicSource, { color: palette.secondaryText }]}
          >
            {item.sourceName}
          </Text>
        </TouchableOpacity>
      ))}
    </View>
  );

  const showNovels = section === 'all' || section === 'novel';
  const showComics = section === 'all' || section === 'comic';
  const isEmpty =
    (showNovels ? shelvedNovels.length + recentNovels.length : 0) +
      (showComics
        ? filteredComicShelf.length + filteredRecentComics.length
        : 0) ===
    0;

  return (
    <DrawerShell
      title="书架"
      rightActions={
        <View style={styles.headerActions}>
          <TouchableOpacity
            onPress={handleImportBook}
            style={[styles.headerBtn, { backgroundColor: palette.pillAccentBg }]}
          >
            <Text style={[styles.headerBtnText, { color: palette.accent }]}>
              + 导入
            </Text>
          </TouchableOpacity>
          <TouchableOpacity
            onPress={reloadBootstrap}
            style={[styles.headerBtn, { backgroundColor: palette.surface }]}
          >
            <Text style={[styles.headerBtnText, { color: palette.text }]}>
              刷新
            </Text>
          </TouchableOpacity>
        </View>
      }
    >
      <ScrollView
        contentContainerStyle={[
          styles.scrollContent,
          { paddingBottom: Math.max(28, safeInsets.bottom + 16) },
        ]}
      >
        <TextInput
          value={filter}
          onChangeText={setFilter}
          placeholder="筛选书架小说或漫画…"
          placeholderTextColor={palette.secondaryText}
          style={[
            styles.searchInput,
            {
              backgroundColor: palette.card,
              borderColor: palette.border,
              color: palette.text,
            },
          ]}
        />

        <View style={styles.segmentRow}>
          {(
            [
              ['all', '全部'],
              ['novel', '小说'],
              ['comic', '漫画'],
            ] as const
          ).map(([key, label]) => {
            const active = section === key;
            return (
              <TouchableOpacity
                key={key}
                onPress={() => setSection(key)}
                style={[
                  styles.segPill,
                  {
                    backgroundColor: active
                      ? palette.accent
                      : palette.card,
                    borderColor: active ? palette.accent : palette.border,
                  },
                ]}
              >
                <Text
                  style={[
                    styles.segText,
                    { color: active ? '#FFFFFF' : palette.text },
                  ]}
                >
                  {label}
                </Text>
              </TouchableOpacity>
            );
          })}
        </View>

        {isEmpty && (
          <View
            style={[
              styles.emptyCard,
              { backgroundColor: palette.card, borderColor: palette.border },
            ]}
          >
            <Text style={[styles.emptyTitle, { color: palette.text }]}>
              书架还没有内容
            </Text>
            <Text style={[styles.emptyDesc, { color: palette.secondaryText }]}>
              支持导入本地 TXT / EPUB / PDF，也可以去「小说」或「漫画」频道在线搜索并加入书架。
            </Text>
            <View style={styles.emptyActions}>
              <TouchableOpacity
                onPress={() => setActiveTab('search')}
                style={[styles.ctaBtn, { backgroundColor: palette.accent }]}
              >
                <Text style={styles.ctaText}>去搜小说</Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={() => setActiveTab('comics')}
                style={[styles.ctaBtn, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.ctaText, { color: palette.text }]}>
                  去逛漫画
                </Text>
              </TouchableOpacity>
            </View>
          </View>
        )}

        {showNovels && shelvedNovels.length > 0 && (
          <View style={styles.group}>
            <Text style={[styles.sectionTitle, { color: palette.secondaryText }]}>
              小说藏书（{shelvedNovels.length}）· 长按管理
            </Text>
            {shelvedNovels.map(renderNovelRow)}
          </View>
        )}

        {showComics && filteredComicShelf.length > 0 && (
          <View style={styles.group}>
            <Text style={[styles.sectionTitle, { color: palette.secondaryText }]}>
              漫画收藏（{filteredComicShelf.length}）· 长按可取消收藏
            </Text>
            {renderComicGrid(filteredComicShelf, true)}
          </View>
        )}

        {showNovels && recentNovels.length > 0 && (
          <View style={styles.group}>
            <Text style={[styles.sectionTitle, { color: palette.secondaryText }]}>
              最近阅读小说
            </Text>
            {recentNovels.map(renderNovelRow)}
          </View>
        )}

        {showComics && filteredRecentComics.length > 0 && (
          <View style={styles.group}>
            <Text style={[styles.sectionTitle, { color: palette.secondaryText }]}>
              最近阅读漫画
            </Text>
            {renderComicGrid(filteredRecentComics, false)}
          </View>
        )}
      </ScrollView>
    </DrawerShell>
  );
};

const styles = StyleSheet.create({
  headerActions: { flexDirection: 'row', gap: 8 },
  headerBtn: {
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: 8,
  },
  headerBtnText: { fontSize: 13, fontWeight: '600' },
  scrollContent: { padding: 14, gap: 14 },
  searchInput: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 10,
    paddingHorizontal: 12,
    paddingVertical: 9,
    fontSize: 14,
  },
  segmentRow: { flexDirection: 'row', gap: 8 },
  segPill: {
    paddingHorizontal: 14,
    paddingVertical: 7,
    borderRadius: 18,
    borderWidth: StyleSheet.hairlineWidth,
  },
  segText: { fontSize: 13, fontWeight: '600' },
  group: { gap: 10 },
  sectionTitle: { fontSize: 12, fontWeight: '600', marginLeft: 2 },
  card: {
    flexDirection: 'row',
    padding: 10,
    borderRadius: 12,
    borderWidth: StyleSheet.hairlineWidth,
    gap: 12,
  },
  cover: { width: 62 },
  cardInfo: { flex: 1, justifyContent: 'space-between', gap: 4 },
  titleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  title: { fontSize: 16, fontWeight: '700', flex: 1 },
  detailPill: { paddingHorizontal: 8, paddingVertical: 3, borderRadius: 6 },
  detailPillText: { fontSize: 12, fontWeight: '600' },
  meta: { fontSize: 13 },
  progressLine: { fontSize: 12 },
  badgesRow: { flexDirection: 'row', gap: 6, flexWrap: 'wrap', marginTop: 2 },
  badge: { paddingHorizontal: 7, paddingVertical: 2, borderRadius: 6 },
  badgeText: { fontSize: 11, fontWeight: '600' },
  comicGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
  comicCell: { width: '31%', gap: 4 },
  comicCover: { width: '100%' },
  comicTitle: { fontSize: 13, fontWeight: '600', lineHeight: 17 },
  comicSource: { fontSize: 11 },
  emptyCard: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 14,
    padding: 20,
    gap: 10,
    alignItems: 'center',
  },
  emptyTitle: { fontSize: 17, fontWeight: '700' },
  emptyDesc: { fontSize: 13, textAlign: 'center', lineHeight: 19 },
  emptyActions: { flexDirection: 'row', gap: 10, marginTop: 4 },
  ctaBtn: { paddingHorizontal: 16, paddingVertical: 9, borderRadius: 10 },
  ctaText: { color: '#FFFFFF', fontSize: 14, fontWeight: '600' },
});
