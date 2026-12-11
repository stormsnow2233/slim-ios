import React, { useCallback, useEffect, useState } from 'react';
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
import type { ComicItem, ComicSourceInfo } from '../types/shijuan';

interface Props {
  jmOnly?: boolean;
}

interface ListComicsResponse {
  items: ComicItem[];
  failures: Record<string, string>;
  sources: ComicSourceInfo[];
}

const ComicGridCard: React.FC<{
  item: ComicItem;
  onPress: () => void;
}> = ({ item, onPress }) => {
  const { palette } = useApp();
  const [coverUrl, setCoverUrl] = useState(item.coverURL ?? '');

  useEffect(() => {
    setCoverUrl(item.coverURL ?? '');
  }, [item.coverURL]);

  useEffect(() => {
    if (coverUrl) {
      return;
    }
    let alive = true;
    callBridge<{ uri: string; coverUrl?: string }>('resolveMissingComicCover', {
      comic: item,
    })
      .then(res => {
        if (alive && (res?.uri || res?.coverUrl)) {
          setCoverUrl(res.uri || res.coverUrl || '');
        }
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [item, coverUrl]);

  return (
    <TouchableOpacity
      style={styles.cardCell}
      onPress={onPress}
      activeOpacity={0.8}
    >
      <CachedImage
        url={coverUrl}
        isJM={item.isJM}
        title={item.title}
        style={styles.cover}
      />
      <Text
        numberOfLines={2}
        style={[styles.cardTitle, { color: palette.text }]}
      >
        {item.title}
      </Text>
      <Text
        numberOfLines={1}
        style={[styles.cardSub, { color: palette.secondaryText }]}
      >
        {item.latest || item.sourceName}
      </Text>
    </TouchableOpacity>
  );
};

export const ComicExploreScreen: React.FC<Props> = ({ jmOnly = false }) => {
  const { palette, comicSources, pushRoute, safeInsets } = useApp();
  const [keyword, setKeyword] = useState('');
  const [selectedSourceId, setSelectedSourceId] = useState<string>('');
  const [loading, setLoading] = useState(false);
  const [items, setItems] = useState<ComicItem[]>([]);
  const [failures, setFailures] = useState<Record<string, string>>({});

  const fetchComics = useCallback(
    async (kw: string, srcId: string) => {
      setLoading(true);
      try {
        const res = await callBridge<ListComicsResponse>('listComics', {
          keyword: kw.trim(),
          jmOnly,
          sourceId: !jmOnly && srcId ? srcId : undefined,
        });
        setItems(res.items ?? []);
        setFailures(res.failures ?? {});
      } catch (err: any) {
        setFailures({ error: err?.message || '加载漫画列表失败' });
      } finally {
        setLoading(false);
      }
    },
    [jmOnly],
  );

  useEffect(() => {
    fetchComics('', selectedSourceId);
  }, [fetchComics, selectedSourceId]);

  const failureEntries = Object.entries(failures);

  return (
    <DrawerShell title={jmOnly ? 'JM 漫画' : '漫画'}>
      <View style={styles.wrapper}>
        <View style={styles.searchRow}>
          <TextInput
            value={keyword}
            onChangeText={setKeyword}
            onSubmitEditing={() => fetchComics(keyword, selectedSourceId)}
            returnKeyType="search"
            placeholder={jmOnly ? '搜索 JM 漫画 / 车牌号…' : '搜索漫画名 / 作者…'}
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
            onPress={() => fetchComics(keyword, selectedSourceId)}
            style={[styles.searchBtn, { backgroundColor: palette.accent }]}
          >
            <Text style={styles.searchBtnText}>搜索</Text>
          </TouchableOpacity>
        </View>

        {!jmOnly && comicSources.length > 0 && (
          <View style={styles.chipsRow}>
            <TouchableOpacity
              onPress={() => setSelectedSourceId('')}
              style={[
                styles.sourceChip,
                {
                  backgroundColor:
                    selectedSourceId === '' ? palette.accent : palette.card,
                  borderColor:
                    selectedSourceId === '' ? palette.accent : palette.border,
                },
              ]}
            >
              <Text
                style={{
                  fontSize: 12,
                  fontWeight: '600',
                  color: selectedSourceId === '' ? '#FFFFFF' : palette.text,
                }}
              >
                全部源
              </Text>
            </TouchableOpacity>
            {comicSources.map(src => {
              const active = selectedSourceId === src.id;
              return (
                <TouchableOpacity
                  key={src.id}
                  onPress={() => setSelectedSourceId(src.id)}
                  style={[
                    styles.sourceChip,
                    {
                      backgroundColor: active ? palette.accent : palette.card,
                      borderColor: active ? palette.accent : palette.border,
                    },
                  ]}
                >
                  <Text
                    style={{
                      fontSize: 12,
                      fontWeight: '600',
                      color: active ? '#FFFFFF' : palette.text,
                    }}
                  >
                    {src.name}
                  </Text>
                </TouchableOpacity>
              );
            })}
          </View>
        )}

        <FlatList
          data={items}
          keyExtractor={item => item.id}
          numColumns={3}
          columnWrapperStyle={styles.gridRow}
          contentContainerStyle={[
            styles.listContent,
            { paddingBottom: Math.max(24, safeInsets.bottom + 14) },
          ]}
          ListHeaderComponent={
            <View style={styles.headerBlock}>
              {loading && (
                <View style={styles.loadingRow}>
                  <ActivityIndicator size="small" color={palette.accent} />
                  <Text
                    style={{ fontSize: 12, color: palette.secondaryText }}
                  >
                    正在聚合加载漫画…
                  </Text>
                </View>
              )}
              {!loading && items.length === 0 && failureEntries.length > 0 && (
                <View
                  style={[
                    styles.warnBanner,
                    { backgroundColor: palette.orangeBanner },
                  ]}
                >
                  {failureEntries.map(([k, msg]) => (
                    <Text
                      key={k}
                      style={[styles.warnText, { color: palette.text }]}
                    >
                      {msg}
                    </Text>
                  ))}
                </View>
              )}
            </View>
          }
          ListEmptyComponent={
            !loading ? (
              <Text
                style={[styles.emptyHint, { color: palette.secondaryText }]}
              >
                暂无匹配漫画，请尝试切换来源或修改关键词（必要时可在设置中配置代理）。
              </Text>
            ) : null
          }
          renderItem={({ item }) => (
            <ComicGridCard
              item={item}
              onPress={() => pushRoute({ name: 'comicDetail', comic: item })}
            />
          )}
        />
      </View>
    </DrawerShell>
  );
};

const styles = StyleSheet.create({
  wrapper: { flex: 1 },
  searchRow: {
    flexDirection: 'row',
    gap: 8,
    paddingHorizontal: 14,
    paddingTop: 12,
    paddingBottom: 8,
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
  chipsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 8,
    paddingHorizontal: 14,
    paddingBottom: 8,
  },
  sourceChip: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 8,
    paddingHorizontal: 11,
    paddingVertical: 5,
  },
  listContent: { paddingHorizontal: 14, gap: 12 },
  headerBlock: { gap: 8 },
  loadingRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingVertical: 4,
  },
  warnBanner: { padding: 10, borderRadius: 10, gap: 3 },
  warnText: { fontSize: 11 },
  gridRow: { gap: 10 },
  cardCell: { flex: 1, maxWidth: '32%', gap: 4 },
  cover: { width: '100%' },
  cardTitle: { fontSize: 13, fontWeight: '600', lineHeight: 17 },
  cardSub: { fontSize: 11 },
  emptyHint: {
    textAlign: 'center',
    fontSize: 13,
    marginTop: 32,
    paddingHorizontal: 24,
    lineHeight: 20,
  },
});
