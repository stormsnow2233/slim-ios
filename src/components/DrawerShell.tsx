import React, { useState } from 'react';
import {
  Modal,
  Pressable,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import { useApp } from '../context/AppContext';
import type { TabKey } from '../types/shijuan';

interface Props {
  title: string;
  rightActions?: React.ReactNode;
  children: React.ReactNode;
}

const TABS: Array<{ key: TabKey; title: string; subtitle: string; icon: string }> = [
  { key: 'shelf', title: '书架', subtitle: '藏书与最近在读', icon: '书' },
  { key: 'search', title: '小说', subtitle: '按书名或作者搜索', icon: '搜' },
  { key: 'comics', title: '漫画', subtitle: '漫画榜单与多源搜索', icon: '漫' },
  { key: 'jm', title: 'JM 漫画', subtitle: '独立漫画来源', icon: 'JM' },
  { key: 'settings', title: '设置', subtitle: '热更新、书源、代理与应用信息', icon: '设' },
];

export const DrawerShell: React.FC<Props> = ({ title, rightActions, children }) => {
  const {
    palette,
    activeTab,
    setActiveTab,
    preferences,
    isOnline,
    isInReader,
    refreshNetwork,
    safeInsets,
  } = useApp();
  const [drawerOpen, setDrawerOpen] = useState(false);
  const jmEnabled = preferences['comic.jm.enabled'];

  return (
    <View style={[styles.container, { backgroundColor: palette.bg }]}>
      {!isOnline && !isInReader && (
        <View
          style={[
            styles.offlineBanner,
            {
              backgroundColor: palette.orangeBanner,
              paddingTop: Math.max(6, safeInsets.top),
            },
          ]}
        >
          <Text numberOfLines={1} style={[styles.offlineText, { color: palette.text }]}>
            离线模式（只显示本机缓存内容）
          </Text>
          <TouchableOpacity onPress={refreshNetwork}>
            <Text style={[styles.retryText, { color: palette.accent }]}>重新检测</Text>
          </TouchableOpacity>
        </View>
      )}

      <View
        style={[
          styles.header,
          {
            backgroundColor: palette.bg,
            borderBottomColor: 'transparent',
            borderBottomWidth: 0,
            paddingTop: !isOnline && !isInReader ? 8 : Math.max(12, safeInsets.top + 4),
          },
        ]}
      >
        <View style={styles.headerLeft}>
          <TouchableOpacity
            onPress={() => setDrawerOpen(true)}
            style={[styles.menuBtn, { backgroundColor: palette.surface }]}
            hitSlop={10}
          >
            <Text style={[styles.menuIcon, { color: palette.text }]}>☰</Text>
          </TouchableOpacity>
          <Text style={[styles.headerTitle, { color: palette.text, fontSize: 28, fontWeight: '800' }]}>{title}</Text>
        </View>
        <View style={styles.headerRight}>{rightActions}</View>
      </View>

      <View style={styles.body}>{children}</View>

      <Modal
        visible={drawerOpen}
        transparent
        animationType={palette.isEink ? 'none' : 'fade'}
        onRequestClose={() => setDrawerOpen(false)}
      >
        <View style={styles.modalBackdrop}>
          <View
            style={[
              styles.drawerPanel,
              {
                backgroundColor: palette.card,
                paddingTop: Math.max(24, safeInsets.top + 12),
                borderRightColor: palette.border,
              },
            ]}
          >
            <Text style={[styles.brand, { color: palette.text }]}>拾卷</Text>
            <Text style={[styles.tagline, { color: palette.secondaryText }]}>
              看小说，也看漫画
            </Text>

            {TABS.filter(t => t.key !== 'jm' || jmEnabled).map(tab => {
              const selected = activeTab === tab.key;
              return (
                <React.Fragment key={tab.key}>
                  {tab.key === 'settings' && (
                    <View
                      style={[styles.divider, { backgroundColor: palette.border }]}
                    />
                  )}
                  <TouchableOpacity
                    onPress={() => {
                      setActiveTab(tab.key);
                      setDrawerOpen(false);
                    }}
                    style={[
                      styles.drawerItem,
                      selected && { backgroundColor: palette.pillAccentBg },
                    ]}
                  >
                    <Text style={styles.drawerIcon}>{tab.icon}</Text>
                    <View style={styles.drawerLabels}>
                      <Text style={[styles.drawerTitle, { color: palette.text }]}>
                        {tab.title}
                      </Text>
                      <Text
                        style={[
                          styles.drawerSub,
                          { color: palette.secondaryText },
                        ]}
                      >
                        {tab.subtitle}
                      </Text>
                    </View>
                    {selected && (
                      <Text style={[styles.checkMark, { color: palette.accent }]}>
                        ✓
                      </Text>
                    )}
                  </TouchableOpacity>
                </React.Fragment>
              );
            })}
          </View>
          <Pressable
            style={styles.backdropDismiss}
            onPress={() => setDrawerOpen(false)}
          />
        </View>
      </Modal>
    </View>
  );
};

const styles = StyleSheet.create({
  container: { flex: 1 },
  offlineBanner: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingBottom: 6,
  },
  offlineText: { fontSize: 12, flex: 1, marginRight: 8 },
  retryText: { fontSize: 12, fontWeight: '600' },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingBottom: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  headerLeft: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  menuBtn: { width: 38, height: 38, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
  menuIcon: { fontSize: 18, fontWeight: '700' },
  headerTitle: { fontSize: 22, fontWeight: '700' },
  headerRight: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  body: { flex: 1 },
  modalBackdrop: {
    flex: 1,
    flexDirection: 'row',
    backgroundColor: 'rgba(0,0,0,0.36)',
  },
  drawerPanel: {
    width: 300,
    height: '100%',
    paddingHorizontal: 18,
    borderRightWidth: StyleSheet.hairlineWidth,
  },
  backdropDismiss: { flex: 1 },
  brand: { fontSize: 30, fontWeight: '800', marginBottom: 4 },
  tagline: { fontSize: 14, marginBottom: 20 },
  divider: { height: StyleSheet.hairlineWidth, marginVertical: 10 },
  drawerItem: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 12,
    borderRadius: 14,
    marginBottom: 4,
    gap: 12,
  },
  drawerIcon: { fontSize: 20, width: 26, textAlign: 'center' },
  drawerLabels: { flex: 1 },
  drawerTitle: { fontSize: 16, fontWeight: '600' },
  drawerSub: { fontSize: 12, marginTop: 2 },
  checkMark: { fontSize: 16, fontWeight: '700' },
});
