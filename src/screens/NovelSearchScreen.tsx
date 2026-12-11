import React, { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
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
import type { Book, SourceDiagnostic } from '../types/shijuan';

interface SearchResponse {
  keyword: string;
  results: Book[];
  diagnostics: SourceDiagnostic[];
  searchError?: string | null;
  fanqieSearchError?: string | null;
}

const QUICK_KEYWORDS = ['剑来', '凡人修仙传', '诡秘之主', '三体', '道诡异仙'];

export const NovelSearchScreen: React.FC = () => {
  const {
    palette,
    preferences,
    searchProgress,
    upsertBook,
    pushRoute,
    showToast,
    safeInsets,
  } = useApp();

  const [keyword, setKeyword] = useState('');
  const [searching, setSearching] = useState(false);
  const [results, setResults] = useState<Book[]>([]);
  const [diagnostics, setDiagnostics] = useState<SourceDiagnostic[]>([]);
  const [searchError, setSearchError] = useState<string | null>(null);
  const [fanqieError, setFanqieError] = useState<string | null>(null);
  const [history, setHistory] = useState<string[]>([]);
  const [openingId, setOpeningId] = useState<string | null>(null);

  useEffect(() => {
    if (!searching || !searchProgress) {
      return;
    }
    if (searchProgress.diagnostics.length > 0) {
      setDiagnostics(searchProgress.diagnostics);
    }
    if (searchProgress.results.length > 0) {
      setResults(searchProgress.results);
    }
  }, [searching, searchProgress]);

  const runSearch = async (rawKw?: string) => {
    const kw = (rawKw ?? keyword).trim();
    if (!kw) {
      showToast('请输入书名、作者或番茄小说链接');
      return;
    }
    setKeyword(kw);
    setSearching(true);
    setSearchError(null);
    setFanqieError(null);
    setResults([]);
    setDiagnostics([]);
    setHistory(prev => [kw, ...prev.filter(x => x !== kw)].slice(0, 8));

    try {
      const res = await callBridge<SearchResponse>('searchNovels', {
        keyword: kw,
      });
      setResults(res.results ?? []);
      setDiagnostics(res.diagnostics ?? []);
      setSearchError(res.searchError ?? null);
      setFanqieError(res.fanqieSearchError ?? null);
    } catch (err: any) {
      setSearchError(err?.message || '搜索失败');
    } finally {
      setSearching(false);
    }
  };

  const handleOpenResult = async (item: Book) => {
    if (openingId) {
      return;
    }
    setOpeningId(item.id);
    try {
      const opened = await callBridge<Book>('openSearchResult', {
        bookID: item.id,
      });
      upsertBook(opened);
      pushRoute({ name: 'bookDetail', bookID: opened.id });
    } catch (err: any) {
      showToast(err?.message || '打开书籍失败');
    } finally {
      setOpeningId(null);
    }
  };

  const handleFillAuthor = async (item: Book) => {
    try {
      const updated = await callBridge<Book | null>('fillSearchAuthor', {
        bookID: item.id,
      });
      if (updated) {
        setResults(prev => prev.map(r => (r.id === updated.id ? updated : r)));
      }
    } catch {
      // Ignore
    }
  };

  return (
    <DrawerShell title="小说">
      <View style={styles.wrapper}>
        <View style={styles.searchBarRow}>
          <TextInput
            value={keyword}
            onChangeText={setKeyword}
            onSubmitEditing={() => runSearch()}
            returnKeyType="search"
            placeholder="书名 / 作者 / 番茄小说 URL"
            placeholderTextColor={palette.secondaryText}
            style={[
              styles.input,
              {
                backgroundColor: palette.card,
                borderColor: palette.border,
                color: palette.text,
              },
            ]}
          />
          <TouchableOpacity
            onPress={() => runSearch()}
            style={[styles.searchBtn, { backgroundColor: palette.accent }]}
          >
            {searching ? (
              <ActivityIndicator size="small" color="#FFFFFF" />
            ) : (
              <Text style={styles.searchBtnText}>搜索</Text>
            )}
          </TouchableOpacity>
        </View>

        <FlatList
          data={results}
          keyExtractor={item => item.id}
          contentContainerStyle={[
            styles.listContent,
            { paddingBottom: Math.max(24, safeInsets.bottom + 12) },
          ]}
          ListHeaderComponent={
            <View style={styles.headerBlock}>
              {(history.length > 0 || results.length === 0) && (
                <View style={styles.chipsWrap}>
                  {(history.length > 0 ? history : QUICK_KEYWORDS).map(item => (
                    <TouchableOpacity
                      key={item}
                      onPress={() => runSearch(item)}
                      style={[
                        styles.chip,
                        {
                          backgroundColor: palette.card,
                          borderColor: palette.border,
                        },
                      ]}
                    >
                      <Text style={[styles.chipText, { color: palette.text }]}>
                        {item}
                      </Text>
                    </TouchableOpacity>
                  ))}
                </View>
              )}

              {diagnostics.length > 0 && Boolean((preferences as unknown as Record<string, unknown>)['dev.mode']) && (
                <View
                  style={[
                    styles.diagCard,
                    {
                      backgroundColor: palette.card,
                      borderColor: palette.border,
                    },
                  ]}
                >
                  <Text style={[styles.diagText, { color: palette.secondaryText }]}>
                    {diagnostics
                      .map(
                        d =>
                          `${d.name}: ${d.status}${d.elapsedMs != null ? ` (${d.elapsedMs}ms)` : ''}`,
                      )
                      .join(' / ')}
                  </Text>
                </View>
              )}

              {(searchError || fanqieError) && (
                <View
                  style={[
                    styles.errorBox,
                    { backgroundColor: palette.orangeBanner },
                  ]}
                >
                  {searchError && (
                    <Text style={[styles.errorText, { color: palette.text }]}>
                      {searchError}
                    </Text>
                  )}
                  {fanqieError && (
                    <Text style={[styles.errorText, { color: palette.text }]}>
                      番茄：{fanqieError}
                    </Text>
                  )}
                </View>
              )}
            </View>
          }
          ListEmptyComponent={
            !searching ? (
              <Text
                style={[styles.emptyHint, { color: palette.secondaryText }]}
              >
                支持多书源并发聚合搜索（番茄小说、轻小说文库、笔趣阁规则源、自定义 Z-Library）。
              </Text>
            ) : null
          }
          renderItem={({ item }) => (
            <TouchableOpacity
              onPress={() => handleOpenResult(item)}
              style={[
                styles.resultCard,
                {
                  backgroundColor: palette.card,
                  borderColor: palette.border,
                },
              ]}
              activeOpacity={0.78}
            >
              <CachedImage
                url={item.coverURL}
                referer={item.sourceName === '轻小说文库' ? 'https://www.wenku8.cc/' : item.sourceURL ?? undefined}
                title={item.title}
                style={styles.cover}
              />
              <View style={styles.infoCol}>
                <Text
                  numberOfLines={1}
                  style={[styles.title, { color: palette.text }]}
                >
                  {item.title}
                </Text>
                <View style={styles.authorRow}>
                  <Text
                    numberOfLines={1}
                    style={[styles.author, { color: palette.secondaryText }]}
                  >
                    {item.author || '未知'} · {item.sourceName}
                  </Text>
                  {!item.author && (
                    <TouchableOpacity onPress={() => handleFillAuthor(item)}>
                      <Text style={{ color: palette.accent, fontSize: 12 }}>
                        补全作者
                      </Text>
                    </TouchableOpacity>
                  )}
                </View>
                <Text
                  numberOfLines={2}
                  style={[styles.intro, { color: palette.secondaryText }]}
                >
                  {item.intro || '暂无简介，点击进入书籍详情拉取目录。'}
                </Text>
              </View>
              {openingId === item.id && <ActivityIndicator size="small" />}
            </TouchableOpacity>
          )}
        />
      </View>
    </DrawerShell>
  );
};

const styles = StyleSheet.create({
  wrapper: { flex: 1 },
  searchBarRow: {
    flexDirection: 'row',
    gap: 8,
    paddingHorizontal: 14,
    paddingTop: 12,
    paddingBottom: 6,
  },
  input: {
    flex: 1,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 10,
    paddingHorizontal: 12,
    paddingVertical: 9,
    fontSize: 14,
  },
  searchBtn: {
    paddingHorizontal: 16,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
  },
  searchBtnText: { color: '#FFFFFF', fontSize: 14, fontWeight: '700' },
  listContent: { paddingHorizontal: 14, gap: 10 },
  headerBlock: { gap: 8, paddingVertical: 6 },
  chipsWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  chip: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 5,
  },
  chipText: { fontSize: 12, fontWeight: '500' },
  diagCard: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 7,
  },
  diagText: { fontSize: 11, lineHeight: 16 },
  errorBox: { padding: 10, borderRadius: 10, gap: 4 },
  errorText: { fontSize: 12 },
  emptyHint: {
    textAlign: 'center',
    fontSize: 13,
    marginTop: 32,
    paddingHorizontal: 20,
    lineHeight: 20,
  },
  resultCard: {
    flexDirection: 'row',
    padding: 10,
    borderRadius: 12,
    borderWidth: StyleSheet.hairlineWidth,
    gap: 10,
    alignItems: 'center',
  },
  cover: { width: 58 },
  infoCol: { flex: 1, gap: 4 },
  title: { fontSize: 15, fontWeight: '700' },
  authorRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  author: { fontSize: 12 },
  intro: { fontSize: 12, lineHeight: 17 },
});
