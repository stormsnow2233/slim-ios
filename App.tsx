import React from 'react';
import {
  ActivityIndicator,
  StatusBar,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { UpdateDialog } from './src/components/UpdateDialog';
import { AppProvider, useApp } from './src/context/AppContext';
import { BookDetailScreen } from './src/screens/BookDetailScreen';
import { ComicDetailScreen } from './src/screens/ComicDetailScreen';
import { ComicExploreScreen } from './src/screens/ComicExploreScreen';
import { ComicReaderScreen } from './src/screens/ComicReaderScreen';
import { NovelReaderScreen } from './src/screens/NovelReaderScreen';
import { NovelSearchScreen } from './src/screens/NovelSearchScreen';
import { SettingsScreen } from './src/screens/SettingsScreen';
import { ShelfScreen } from './src/screens/ShelfScreen';

const RootNavigator: React.FC = () => {
  const {
    ready,
    palette,
    activeTab,
    currentRoute,
    toastMessage,
    safeInsets,
    pendingUpdate,
    setPendingUpdate,
    setPreference,
  } = useApp();

  const renderContent = () => {
    if (!ready) {
      return (
        <View style={[styles.splash, { backgroundColor: palette.bg }]}>
          <ActivityIndicator size="large" color={palette.accent} />
          <Text style={[styles.splashText, { color: palette.secondaryText }]}>
            拾卷启动中…
          </Text>
        </View>
      );
    }

    switch (currentRoute.name) {
      case 'bookDetail':
        return <BookDetailScreen bookID={currentRoute.bookID} />;
      case 'novelReader':
        return (
          <NovelReaderScreen
            bookID={currentRoute.bookID}
            initialChapterID={currentRoute.chapterID}
          />
        );
      case 'comicDetail':
        return <ComicDetailScreen comic={currentRoute.comic} />;
      case 'comicReader':
        return (
          <ComicReaderScreen
            comic={currentRoute.comic}
            chapters={currentRoute.chapters}
            initialEpisodeIndex={currentRoute.episodeIndex}
          />
        );
      case 'root':
      default:
        switch (activeTab) {
          case 'search':
            return <NovelSearchScreen />;
          case 'comics':
            return <ComicExploreScreen jmOnly={false} />;
          case 'jm':
            return <ComicExploreScreen jmOnly />;
          case 'settings':
            return <SettingsScreen />;
          case 'shelf':
          default:
            return <ShelfScreen />;
        }
    }
  };

  return (
    <View style={[styles.root, { backgroundColor: palette.bg }]}>
      <StatusBar
        barStyle={palette.isDark ? 'light-content' : 'dark-content'}
      />
      {renderContent()}
      <UpdateDialog
        info={pendingUpdate}
        onDismiss={() => setPendingUpdate(null)}
        onIgnoreVersion={ver => {
          setPreference('ota.ignoredVersion', ver);
          setPendingUpdate(null);
        }}
      />
      {Boolean(toastMessage) && (
        <View
          pointerEvents="none"
          style={[
            styles.toastWrap,
            { bottom: Math.max(36, safeInsets.bottom + 24) },
          ]}
        >
          <View style={styles.toastPill}>
            <Text style={styles.toastText}>{toastMessage}</Text>
          </View>
        </View>
      )}
    </View>
  );
};

export const App: React.FC = () => (
  <AppProvider>
    <RootNavigator />
  </AppProvider>
);

const styles = StyleSheet.create({
  root: { flex: 1 },
  splash: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 12,
  },
  splashText: { fontSize: 14 },
  toastWrap: {
    position: 'absolute',
    left: 24,
    right: 24,
    alignItems: 'center',
  },
  toastPill: {
    backgroundColor: 'rgba(28, 28, 30, 0.92)',
    paddingHorizontal: 16,
    paddingVertical: 9,
    borderRadius: 18,
  },
  toastText: {
    color: '#FFFFFF',
    fontSize: 13,
    fontWeight: '600',
    textAlign: 'center',
  },
});

export default App;
