import React, { useState } from 'react';
import {
  Modal,
  ScrollView,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import { useApp } from '../context/AppContext';
import { callBridge } from '../native/bridge';
import type { OTACheckResult, OTAInfo } from '../types/shijuan';

interface Props {
  info: OTACheckResult | null;
  onDismiss: () => void;
  onIgnoreVersion: (version: string) => void;
}

export const UpdateDialog: React.FC<Props> = ({
  info,
  onDismiss,
  onIgnoreVersion,
}) => {
  const { palette, preferences, otaProgress, setOta, showToast } = useApp();
  const [downloading, setDownloading] = useState(false);
  const [errorMsg, setErrorMsg] = useState('');

  if (!info) {
    return null;
  }

  const sizeKB = info.bundleSize > 0 ? Math.round(info.bundleSize / 1024) : 0;
  const pct = Math.min(
    100,
    Math.max(0, Math.round((otaProgress?.progress ?? 0) * 100)),
  );
  const statusText = otaProgress?.message || '正在下载热更新压缩包…';

  const handleUpdateNow = async () => {
    if (downloading) {
      return;
    }
    if (info.requiresNativeUpgrade) {
      showToast(`此更新需要重新签名安装 Build ${info.minNativeBuild}+ IPA`);
      onDismiss();
      return;
    }
    setDownloading(true);
    setErrorMsg('');
    try {
      const nextOta = await callBridge<OTAInfo>('applyOTAUpdate', {
        customMirror: (preferences['ota.customMirror'] ?? '').trim(),
      });
      setOta(nextOta);
      setDownloading(false);
      onDismiss();
      showToast('热更新完成，正在重载界面…');
    } catch (err: any) {
      setDownloading(false);
      setErrorMsg(err?.message || '热更新失败，请稍后重试');
    }
  };

  return (
    <Modal
      visible={Boolean(info)}
      transparent
      animationType={palette.isEink ? 'none' : 'fade'}
      onRequestClose={() => {
        if (!downloading) {
          onDismiss();
        }
      }}
    >
      <View style={styles.backdrop}>
        <View
          style={[
            styles.dialogCard,
            {
              backgroundColor: palette.card,
              borderColor: palette.border,
            },
          ]}
        >
          {/* Header matching Android UpdateDialog */}
          <View style={styles.titleRow}>
            <View
              style={[
                styles.iconBadge,
                { backgroundColor: palette.pillAccentBg },
              ]}
            >
              <Text style={[styles.iconText, { color: palette.accent }]}>
                ✦
              </Text>
            </View>
            <View style={styles.titleCol}>
              <Text style={[styles.title, { color: palette.text }]}>
                发现新版本 v{info.remoteBundleVersion}
              </Text>
              <Text style={[styles.subtitle, { color: palette.secondaryText }]}>
                热更新压缩包 #{info.remoteBundleNumber}
                {sizeKB > 0 ? ` · ${sizeKB} KB` : ''}
                {info.requiresNativeUpgrade
                  ? ` · 需重签底座 Build ${info.minNativeBuild}+`
                  : ' · 免重签应用内直更'}
              </Text>
            </View>
          </View>

          <Text style={[styles.sectionLabel, { color: palette.text }]}>
            更新内容：
          </Text>

          <View
            style={[
              styles.changelogBox,
              {
                backgroundColor: palette.surface,
                borderColor: palette.border,
              },
            ]}
          >
            <ScrollView
              style={styles.changelogScroll}
              showsVerticalScrollIndicator
            >
              <Text
                style={[
                  styles.changelogText,
                  { color: palette.secondaryText },
                ]}
              >
                {info.changelog?.trim() ||
                  '本次更新包含界面优化、规则与资源同步及体验修复。'}
              </Text>
            </ScrollView>
          </View>

          {downloading && (
            <View style={styles.progressSection}>
              <View
                style={[
                  styles.progressTrack,
                  { backgroundColor: palette.border },
                ]}
              >
                <View
                  style={[
                    styles.progressFill,
                    {
                      width: `${pct}%`,
                      backgroundColor: palette.accent,
                    },
                  ]}
                />
              </View>
              <View style={styles.progressMeta}>
                <Text
                  numberOfLines={1}
                  style={[styles.progressStatus, { color: palette.accent }]}
                >
                  {statusText}
                </Text>
                <Text style={[styles.progressPct, { color: palette.text }]}>
                  {pct}%
                </Text>
              </View>
            </View>
          )}

          {!!errorMsg && (
            <Text style={[styles.errorText, { color: palette.danger }]}>
              下载失败：{errorMsg}
            </Text>
          )}

          {!downloading && (
            <View style={styles.actionsRow}>
              <TouchableOpacity
                onPress={() => onIgnoreVersion(info.remoteBundleVersion)}
                style={styles.textBtn}
              >
                <Text
                  style={[styles.textBtnLabel, { color: palette.secondaryText }]}
                >
                  不再提示
                </Text>
              </TouchableOpacity>

              <View style={styles.rightBtns}>
                <TouchableOpacity onPress={onDismiss} style={styles.textBtn}>
                  <Text style={[styles.textBtnLabel, { color: palette.accent }]}>
                    稍后
                  </Text>
                </TouchableOpacity>
                <TouchableOpacity
                  onPress={handleUpdateNow}
                  style={[
                    styles.primaryBtn,
                    { backgroundColor: palette.accent },
                  ]}
                >
                  <Text style={styles.primaryBtnText}>
                    {info.requiresNativeUpgrade ? '知道了' : '立即更新'}
                  </Text>
                </TouchableOpacity>
              </View>
            </View>
          )}
        </View>
      </View>
    </Modal>
  );
};

const styles = StyleSheet.create({
  backdrop: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.48)',
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 22,
  },
  dialogCard: {
    width: '100%',
    maxWidth: 420,
    borderRadius: 20,
    borderWidth: StyleSheet.hairlineWidth,
    padding: 20,
    gap: 12,
  },
  titleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
  },
  iconBadge: {
    width: 38,
    height: 38,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  iconText: {
    fontSize: 18,
    fontWeight: '700',
  },
  titleCol: {
    flex: 1,
    gap: 2,
  },
  title: {
    fontSize: 17,
    fontWeight: '800',
  },
  subtitle: {
    fontSize: 12,
  },
  sectionLabel: {
    fontSize: 13,
    fontWeight: '700',
  },
  changelogBox: {
    borderRadius: 14,
    borderWidth: StyleSheet.hairlineWidth,
    maxHeight: 240,
    paddingHorizontal: 14,
    paddingVertical: 12,
  },
  changelogScroll: {
    flexGrow: 0,
  },
  changelogText: {
    fontSize: 13,
    lineHeight: 20,
  },
  progressSection: {
    gap: 6,
    marginTop: 2,
  },
  progressTrack: {
    height: 6,
    borderRadius: 3,
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
    borderRadius: 3,
  },
  progressMeta: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  progressStatus: {
    fontSize: 11,
    flex: 1,
  },
  progressPct: {
    fontSize: 11,
    fontWeight: '700',
    fontVariant: ['tabular-nums'],
  },
  errorText: {
    fontSize: 12,
    lineHeight: 17,
  },
  actionsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: 4,
  },
  rightBtns: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  textBtn: {
    paddingHorizontal: 10,
    paddingVertical: 8,
  },
  textBtnLabel: {
    fontSize: 14,
    fontWeight: '600',
  },
  primaryBtn: {
    paddingHorizontal: 18,
    paddingVertical: 9,
    borderRadius: 12,
  },
  primaryBtnText: {
    color: '#FFFFFF',
    fontSize: 14,
    fontWeight: '700',
  },
});
