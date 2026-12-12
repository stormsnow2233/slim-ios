import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  Modal,
  ScrollView,
  Share,
  StyleSheet,
  Switch,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import { DrawerShell } from '../components/DrawerShell';
import { useApp } from '../context/AppContext';
import { callBridge, subscribeBridgeEvents } from '../native/bridge';
import type {
  CacheSummaryPayload,
  OTACheckResult,
  OTAInfo,
  SourcesConfig,
} from '../types/shijuan';

interface NetworkConfigPayload {
  customBaseURL: string;
  local: {
    enabled: boolean;
    socks: boolean;
    host: string;
    port: string;
    username: string;
    password: string;
  };
}

export const SettingsScreen: React.FC = () => {
  const {
    palette,
    preferences,
    setPreference,
    ota,
    setOta,
    setPendingUpdate,
    otaProgress,
    reloadBootstrap,
    showToast,
    safeInsets,
  } = useApp();

  // OTA states
  const [mirrorInput, setMirrorInput] = useState(preferences['ota.customMirror'] ?? '');
  const [otaBusy, setOtaBusy] = useState(false);
  const [otaCheck, setOtaCheck] = useState<OTACheckResult | null>(null);

  // Sources
  const [sourcesCfg, setSourcesCfg] = useState<SourcesConfig | null>(null);
  const [probeMap, setProbeMap] = useState<Record<string, string>>({});
  const [probingAll, setProbingAll] = useState(false);
  const [newSrcName, setNewSrcName] = useState('');
  const [newSrcUrl, setNewSrcUrl] = useState('');
  const [ruleJsonText, setRuleJsonText] = useState('');
  const [ruleModalOpen, setRuleModalOpen] = useState(false);

  // Network & Proxy
  const [netCustomUrl, setNetCustomUrl] = useState('');
  const [proxyEnabled, setProxyEnabled] = useState(false);
  const [proxySocks, setProxySocks] = useState(false);
  const [proxyHost, setProxyHost] = useState('127.0.0.1');
  const [proxyPort, setProxyPort] = useState('7890');
  const [proxyUser, setProxyUser] = useState('');
  const [proxyPass, setProxyPass] = useState('');
  const [clashNode, setClashNode] = useState('');
  const [checksMap, setChecksMap] = useState<Record<string, string>>({});
  const [checkingNet, setCheckingNet] = useState(false);

  // Cache & Dev
  const [cacheSummary, setCacheSummary] = useState<CacheSummaryPayload | null>(null);
  const [logsModalOpen, setLogsModalOpen] = useState(false);
  const [devLogsText, setDevLogsText] = useState('');

  // Hidden JM 10-tap counter
  const aboutTapRef = useRef({ count: 0, lastAt: 0 });

  const loadSettingsData = useCallback(async () => {
    try {
      const [src, net, cache] = await Promise.all([
        callBridge<SourcesConfig>('getSourcesConfig'),
        callBridge<NetworkConfigPayload>('getNetworkConfig'),
        callBridge<CacheSummaryPayload>('getCacheSummary'),
      ]);
      setSourcesCfg(src);
      setNetCustomUrl(net.customBaseURL ?? '');
      setProxyEnabled(Boolean(net.local?.enabled));
      setProxySocks(Boolean(net.local?.socks));
      setProxyHost(net.local?.host || '127.0.0.1');
      setProxyPort(net.local?.port || '7890');
      setProxyUser(net.local?.username ?? '');
      setProxyPass(net.local?.password ?? '');
      setCacheSummary(cache);
    } catch {
      // Ignore partial load error
    }
  }, []);

  useEffect(() => {
    setMirrorInput(preferences['ota.customMirror'] ?? '');
  }, [preferences]);

  useEffect(() => {
    loadSettingsData();
    const unsub = subscribeBridgeEvents(evt => {
      if (evt.type === 'probeProgress' && evt.data?.id) {
        setProbeMap(prev => ({
          ...prev,
          [String(evt.data.id)]: String(evt.data.status ?? ''),
        }));
      }
    });
    return unsub;
  }, [loadSettingsData]);

  // MARK: - OTA Handlers

  const saveMirror = async () => {
    await setPreference('ota.customMirror', mirrorInput.trim());
    showToast('已保存镜像设置');
  };

  const handleCheckOTA = async () => {
    if (otaBusy) {
      return;
    }
    setOtaBusy(true);
    try {
      const res = await callBridge<OTACheckResult>('checkOTAUpdate', {
        customMirror: mirrorInput.trim(),
      });
      setOtaCheck(res);
      if (res.hasUpdate || res.requiresNativeUpgrade) {
        setPendingUpdate(res);
      } else {
        showToast('当前已是最新版本');
      }
    } catch (err: any) {
      showToast(err?.message || '检查热更新失败');
    } finally {
      setOtaBusy(false);
    }
  };

  const handleApplyOTA = async () => {
    if (otaBusy) {
      return;
    }
    setOtaBusy(true);
    try {
      const nextOta = await callBridge<OTAInfo>('applyOTAUpdate', {
        customMirror: mirrorInput.trim(),
      });
      setOta(nextOta);
      showToast('热更新完成，正在重载界面…');
    } catch (err: any) {
      showToast(err?.message || '热更新失败');
    } finally {
      setOtaBusy(false);
    }
  };

  const handleRollbackOTA = async () => {
    if (otaBusy) {
      return;
    }
    setOtaBusy(true);
    try {
      const nextOta = await callBridge<OTAInfo>('rollbackOTA');
      setOta(nextOta);
      setOtaCheck(null);
      showToast('已回退至内置初始包并重载');
    } catch (err: any) {
      showToast(err?.message || '回退失败');
    } finally {
      setOtaBusy(false);
    }
  };

  // MARK: - Source & Rule Handlers

  const toggleBuiltinSource = async (id: 'zlib' | 'fanqie', enabled: boolean) => {
    await callBridge('setBuiltinSourceEnabled', { id, enabled }).catch(() => {});
    setSourcesCfg(prev =>
      prev
        ? {
            ...prev,
            zlibEnabled: id === 'zlib' ? enabled : prev.zlibEnabled,
            fanqieEnabled: id === 'fanqie' ? enabled : prev.fanqieEnabled,
          }
        : prev,
    );
  };

  const handleProbeSingle = async (id: string) => {
    setProbeMap(prev => ({ ...prev, [id]: '测速中…' }));
    try {
      const res = await callBridge<{ id: string; status: string }>('probeSource', {
        id,
      });
      setProbeMap(prev => ({ ...prev, [id]: res.status }));
    } catch (err: any) {
      setProbeMap(prev => ({ ...prev, [id]: err?.message || '测速失败' }));
    }
  };

  const handleProbeAll = async () => {
    if (probingAll) {
      return;
    }
    setProbingAll(true);
    try {
      const res = await callBridge<{ results: Record<string, string> }>(
        'probeAllSources',
      );
      if (res?.results) {
        setProbeMap(prev => ({ ...prev, ...res.results }));
      }
      showToast('全部书源测速完成');
    } catch (err: any) {
      showToast(err?.message || '全量测速失败');
    } finally {
      setProbingAll(false);
    }
  };

  const handleAddCustomSource = async () => {
    try {
      const customSources = await callBridge<SourcesConfig['customSources']>(
        'addCustomSource',
        { name: newSrcName, baseURL: newSrcUrl },
      );
      setSourcesCfg(prev => (prev ? { ...prev, customSources } : prev));
      setNewSrcName('');
      setNewSrcUrl('');
      showToast('已添加书源');
    } catch (err: any) {
      showToast(err?.message || '添加失败');
    }
  };

  const handleImportRule = async (comicsOnly: boolean) => {
    try {
      const ruleSources = await callBridge<SourcesConfig['ruleSources']>(
        'importRuleJSON',
        { json: ruleJsonText, comicsOnly },
      );
      setSourcesCfg(prev => (prev ? { ...prev, ruleSources } : prev));
      setRuleJsonText('');
      setRuleModalOpen(false);
      await reloadBootstrap();
      showToast('规则导入成功');
    } catch (err: any) {
      showToast(err?.message || '规则格式无效');
    }
  };

  // MARK: - Network & Cache Handlers

  const handleSaveNetwork = async () => {
    try {
      await callBridge('saveNetworkConfig', {
        customBaseURL: netCustomUrl,
        enabled: proxyEnabled,
        socks: proxySocks,
        host: proxyHost,
        port: proxyPort,
        username: proxyUser,
        password: proxyPass,
      });
      showToast('已保存网络与代理设置');
    } catch (err: any) {
      showToast(err?.message || '保存失败');
    }
  };

  const handleDetectClash = async () => {
    try {
      const res = await callBridge<{ node: string }>('detectClashNode', {
        host: proxyHost,
      });
      setClashNode(res.node);
    } catch (err: any) {
      setClashNode(err?.message || '检测失败');
    }
  };

  const handleConnectivityCheck = async () => {
    setCheckingNet(true);
    try {
      const res = await callBridge<{ checks: Record<string, string> }>(
        'runConnectivityChecks',
      );
      setChecksMap(res.checks ?? {});
    } catch (err: any) {
      showToast(err?.message || '检测失败');
    } finally {
      setCheckingNet(false);
    }
  };

  const handleClearCache = async (opts?: { bookID?: string; comicUrl?: string }) => {
    try {
      await callBridge('clearCache', opts ?? {});
      await reloadBootstrap();
      await loadSettingsData();
      showToast('已清理缓存');
    } catch (err: any) {
      showToast(err?.message || '清理失败');
    }
  };

  const handleAboutTap = async () => {
    const now = Date.now();
    if (now - aboutTapRef.current.lastAt > 2500) {
      aboutTapRef.current.count = 0;
    }
    aboutTapRef.current.lastAt = now;
    aboutTapRef.current.count += 1;
    if (aboutTapRef.current.count >= 10) {
      aboutTapRef.current.count = 0;
      const next = !preferences['comic.jm.enabled'];
      await setPreference('comic.jm.enabled', next);
      showToast(next ? '已开启 JM 漫画入口' : '已隐藏 JM 漫画入口');
    }
  };

  const openDevLogs = async () => {
    try {
      const res = await callBridge<{ text: string }>('getDevLogs');
      setDevLogsText(res.text || '暂无日志');
      setLogsModalOpen(true);
    } catch {
      showToast('读取日志失败');
    }
  };

  const einkEnabled = preferences['eink.enabled'];

  return (
    <DrawerShell title="设置">
      <ScrollView
        contentContainerStyle={[
          styles.scrollContent,
          { paddingBottom: Math.max(30, safeInsets.bottom + 18) },
        ]}
      >
        {/* 1. Self-hosted OTA Hot Update */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <View style={styles.cardHeader}>
            <Text style={[styles.cardTitle, { color: palette.text }]}>
              应用内热更新（免重签）
            </Text>
            <Text
              style={{
                fontSize: 12,
                fontWeight: '600',
                color: ota?.isHotUpdated
                  ? palette.pillGreenText
                  : palette.secondaryText,
              }}
            >
              {ota?.isHotUpdated ? '热更新已生效' : '内置初始包'}
            </Text>
          </View>

          <Text style={[styles.infoLine, { color: palette.secondaryText }]}>
            原生底座：v{ota?.nativeVersion ?? '5.01'} (Build{' '}
            {ota?.nativeBuild ?? '-'}) · 界面与规则直接从 GitHub 自托管分支拉取，无需重签 IPA。
          </Text>
          <Text style={[styles.infoLine, { color: palette.text }]}>
            当前 Bundle：v{ota?.activeBundleVersion ?? '5.01.0'} (#
            {ota?.activeBundleNumber ?? 50100})
          </Text>
          {ota?.isHotUpdated && (
            <Text style={[styles.infoLine, { color: palette.secondaryText }]}>
              SHA-256：{ota.activeSha256.slice(0, 16)}… · {ota.changelog || '无摘要'}
            </Text>
          )}

          <TextInput
            value={mirrorInput}
            onChangeText={setMirrorInput}
            placeholder="可选自定义镜像根地址（默认 Raw + ghfast + gh-proxy）"
            placeholderTextColor={palette.secondaryText}
            autoCapitalize="none"
            autoCorrect={false}
            style={[
              styles.input,
              {
                backgroundColor: palette.bg,
                borderColor: palette.border,
                color: palette.text,
              },
            ]}
          />

          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              启动时自动检查更新（弹窗提示）
            </Text>
            <Switch
              value={preferences['ota.autoCheck']}
              onValueChange={v => setPreference('ota.autoCheck', v)}
            />
          </View>

          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={handleCheckOTA}
              disabled={otaBusy}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.text }]}>
                检查热更新
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              onPress={handleApplyOTA}
              disabled={otaBusy}
              style={[styles.btn, { backgroundColor: palette.accent }]}
            >
              {otaBusy ? (
                <ActivityIndicator size="small" color="#FFFFFF" />
              ) : (
                <Text style={[styles.btnText, { color: '#FFFFFF' }]}>
                  立即热更新并重载
                </Text>
              )}
            </TouchableOpacity>
          </View>

          {otaBusy && otaProgress && (
            <View
              style={[
                styles.progressBox,
                { backgroundColor: palette.pillAccentBg },
              ]}
            >
              <Text style={{ fontSize: 12, color: palette.accent }}>
                {Math.round(otaProgress.progress * 100)}% ·{' '}
                {otaProgress.message}
              </Text>
            </View>
          )}

          {otaCheck && (
            <View
              style={[styles.checkBox, { backgroundColor: palette.surface }]}
            >
              <Text style={{ fontSize: 12, color: palette.text }}>
                远端版本：v{otaCheck.remoteBundleVersion} (#
                {otaCheck.remoteBundleNumber}) ·{' '}
                {Math.round(otaCheck.bundleSize / 1024)} KB
              </Text>
              {!!otaCheck.changelog && (
                <Text style={{ fontSize: 12, color: palette.secondaryText }}>
                  更新说明：{otaCheck.changelog}
                </Text>
              )}
            </View>
          )}

          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={saveMirror}
              style={[styles.smallAction, { backgroundColor: palette.surface }]}
            >
              <Text style={{ fontSize: 12, color: palette.accent }}>
                保存镜像地址
              </Text>
            </TouchableOpacity>
            {ota?.isHotUpdated && (
              <TouchableOpacity
                onPress={handleRollbackOTA}
                style={[styles.smallAction, { backgroundColor: palette.surface }]}
              >
                <Text style={{ fontSize: 12, color: palette.danger }}>
                  回退至内置初始包
                </Text>
              </TouchableOpacity>
            )}
          </View>
        </View>

        {/* 2. Reader & E-Ink Display */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <Text style={[styles.cardTitle, { color: palette.text }]}>
            阅读与墨水屏 (E-Ink)
          </Text>

          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              墨水屏极简模式（禁用动画 + 高对比）
            </Text>
            <Switch
              value={einkEnabled}
              onValueChange={v => setPreference('eink.enabled', v)}
            />
          </View>

          {einkEnabled && (
            <>
              <View style={styles.rowBtns}>
                {(['oled', 'lcd'] as const).map(panel => {
                  const active = preferences['eink.panel'] === panel;
                  return (
                    <TouchableOpacity
                      key={panel}
                      onPress={() => setPreference('eink.panel', panel)}
                      style={[
                        styles.btn,
                        {
                          backgroundColor: active
                            ? palette.accent
                            : palette.surface,
                        },
                      ]}
                    >
                      <Text
                        style={{
                          fontSize: 13,
                          fontWeight: '600',
                          color: active ? '#FFFFFF' : palette.text,
                        }}
                      >
                        {panel === 'oled' ? 'OLED 纯黑' : 'LCD 高对比'}
                      </Text>
                    </TouchableOpacity>
                  );
                })}
              </View>
              {preferences['eink.panel'] === 'lcd' && (
                <View style={styles.switchRow}>
                  <Text style={[styles.switchLabel, { color: palette.text }]}>
                    LCD 深色纸底
                  </Text>
                  <Switch
                    value={preferences['eink.lcdDark']}
                    onValueChange={v => setPreference('eink.lcdDark', v)}
                  />
                </View>
              )}
            </>
          )}

          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              阅读时底部常驻章节与页码进度
            </Text>
            <Switch
              value={preferences['reader.showProgress']}
              onValueChange={v => setPreference('reader.showProgress', v)}
            />
          </View>

          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={async () => {
                try {
                  const res = await callBridge<{
                    cancelled: boolean;
                    backgroundUri?: string;
                  }>('pickNovelBackground');
                  if (!res.cancelled) {
                    await reloadBootstrap();
                    showToast('已更新阅读背景图');
                  }
                } catch (err: any) {
                  showToast(err?.message || '选图失败');
                }
              }}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.accent }]}>
                选择小说背景图
              </Text>
            </TouchableOpacity>
            {!!preferences.novelBackgroundUri && (
              <TouchableOpacity
                onPress={async () => {
                  await callBridge('removeNovelBackground').catch(() => {});
                  await reloadBootstrap();
                  showToast('已清除背景图');
                }}
                style={[styles.btn, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.btnText, { color: palette.danger }]}>
                  移除背景图
                </Text>
              </TouchableOpacity>
            )}
          </View>
        </View>

        {/* 3. Book Sources & Rules */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <View style={styles.cardHeader}>
            <Text style={[styles.cardTitle, { color: palette.text }]}>
              书源与规则管理
            </Text>
            <TouchableOpacity
              onPress={handleProbeAll}
              disabled={probingAll}
              hitSlop={8}
            >
              <Text
                style={{
                  fontSize: 13,
                  fontWeight: '600',
                  color: palette.accent,
                }}
              >
                {probingAll ? '测速中…' : '全量测速'}
              </Text>
            </TouchableOpacity>
          </View>

          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              Z-Library 书源
            </Text>
            <Switch
              value={Boolean(sourcesCfg?.zlibEnabled)}
              onValueChange={v => toggleBuiltinSource('zlib', v)}
            />
          </View>
          <View style={styles.switchRow}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.switchLabel, { color: palette.text }]}>
                番茄小说
              </Text>
              {!!probeMap.fanqie && (
                <Text style={{ fontSize: 11, color: palette.secondaryText }}>
                  {probeMap.fanqie}
                </Text>
              )}
            </View>
            <TouchableOpacity
              onPress={() => handleProbeSingle('fanqie')}
              style={{ marginRight: 10 }}
            >
              <Text style={{ fontSize: 12, color: palette.accent }}>测速</Text>
            </TouchableOpacity>
            <Switch
              value={Boolean(sourcesCfg?.fanqieEnabled)}
              onValueChange={v => toggleBuiltinSource('fanqie', v)}
            />
          </View>

          {(sourcesCfg?.ruleSources ?? []).map(src => (
            <View key={src.id} style={styles.sourceRow}>
              <View style={{ flex: 1 }}>
                <Text style={{ fontSize: 13, fontWeight: '600', color: palette.text }}>
                  {src.name} {src.isComic ? '[漫画]' : ''}
                </Text>
                <Text
                  numberOfLines={1}
                  style={{ fontSize: 11, color: palette.secondaryText }}
                >
                  {probeMap[src.id] || src.baseURL}
                </Text>
              </View>
              <TouchableOpacity
                onPress={() => handleProbeSingle(src.id)}
                style={{ paddingHorizontal: 8 }}
              >
                <Text style={{ fontSize: 12, color: palette.accent }}>测速</Text>
              </TouchableOpacity>
              <Switch
                value={src.enabled}
                onValueChange={async v => {
                  await callBridge('setRuleSourceEnabled', {
                    id: src.id,
                    enabled: v,
                  }).catch(() => {});
                  loadSettingsData();
                }}
              />
            </View>
          ))}

          {(sourcesCfg?.customSources ?? []).map(src => (
            <View key={src.id} style={styles.sourceRow}>
              <View style={{ flex: 1 }}>
                <Text style={{ fontSize: 13, fontWeight: '600', color: palette.text }}>
                  {src.name} [ZLib镜像]
                </Text>
                <Text
                  numberOfLines={1}
                  style={{ fontSize: 11, color: palette.secondaryText }}
                >
                  {probeMap[src.id] || src.baseURL}
                </Text>
              </View>
              <TouchableOpacity
                onPress={async () => {
                  await callBridge('removeCustomSource', { id: src.id }).catch(
                    () => {},
                  );
                  loadSettingsData();
                }}
                style={{ paddingHorizontal: 8 }}
              >
                <Text style={{ fontSize: 12, color: palette.danger }}>删除</Text>
              </TouchableOpacity>
              <Switch
                value={src.enabled}
                onValueChange={async v => {
                  await callBridge('setCustomSourceEnabled', {
                    id: src.id,
                    enabled: v,
                  }).catch(() => {});
                  loadSettingsData();
                }}
              />
            </View>
          ))}

          <View style={styles.rowBtns}>
            <TextInput
              value={newSrcName}
              onChangeText={setNewSrcName}
              placeholder="镜像名称"
              placeholderTextColor={palette.secondaryText}
              style={[
                styles.inputHalf,
                {
                  backgroundColor: palette.bg,
                  borderColor: palette.border,
                  color: palette.text,
                },
              ]}
            />
            <TextInput
              value={newSrcUrl}
              onChangeText={setNewSrcUrl}
              placeholder="https://..."
              placeholderTextColor={palette.secondaryText}
              autoCapitalize="none"
              style={[
                styles.inputHalf,
                {
                  flex: 2,
                  backgroundColor: palette.bg,
                  borderColor: palette.border,
                  color: palette.text,
                },
              ]}
            />
          </View>
          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={handleAddCustomSource}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.accent }]}>
                添加自定义源
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              onPress={() => setRuleModalOpen(true)}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.accent }]}>
                导入 JSON 规则
              </Text>
            </TouchableOpacity>
          </View>
        </View>

        {/* 4. Network & Proxy */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <Text style={[styles.cardTitle, { color: palette.text }]}>
            网络与代理配置
          </Text>

          <TextInput
            value={netCustomUrl}
            onChangeText={setNetCustomUrl}
            placeholder="自定义 Z-Library 反代基址（可选）"
            placeholderTextColor={palette.secondaryText}
            autoCapitalize="none"
            style={[
              styles.input,
              {
                backgroundColor: palette.bg,
                borderColor: palette.border,
                color: palette.text,
              },
            ]}
          />

          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              启用本地代理 (HTTP / SOCKS5)
            </Text>
            <Switch value={proxyEnabled} onValueChange={setProxyEnabled} />
          </View>

          {proxyEnabled && (
            <>
              <View style={styles.switchRow}>
                <Text style={[styles.switchLabel, { color: palette.text }]}>
                  使用 SOCKS5（关闭则为 HTTP）
                </Text>
                <Switch value={proxySocks} onValueChange={setProxySocks} />
              </View>
              <View style={styles.rowBtns}>
                <TextInput
                  value={proxyHost}
                  onChangeText={setProxyHost}
                  placeholder="主机"
                  placeholderTextColor={palette.secondaryText}
                  autoCapitalize="none"
                  style={[
                    styles.inputHalf,
                    {
                      flex: 2,
                      backgroundColor: palette.bg,
                      borderColor: palette.border,
                      color: palette.text,
                    },
                  ]}
                />
                <TextInput
                  value={proxyPort}
                  onChangeText={setProxyPort}
                  placeholder="端口"
                  placeholderTextColor={palette.secondaryText}
                  keyboardType="numeric"
                  style={[
                    styles.inputHalf,
                    {
                      backgroundColor: palette.bg,
                      borderColor: palette.border,
                      color: palette.text,
                    },
                  ]}
                />
              </View>
              <View style={styles.rowBtns}>
                <TextInput
                  value={proxyUser}
                  onChangeText={setProxyUser}
                  placeholder="用户名（可选）"
                  placeholderTextColor={palette.secondaryText}
                  autoCapitalize="none"
                  style={[
                    styles.inputHalf,
                    {
                      backgroundColor: palette.bg,
                      borderColor: palette.border,
                      color: palette.text,
                    },
                  ]}
                />
                <TextInput
                  value={proxyPass}
                  onChangeText={setProxyPass}
                  placeholder="密码（可选）"
                  placeholderTextColor={palette.secondaryText}
                  secureTextEntry
                  style={[
                    styles.inputHalf,
                    {
                      backgroundColor: palette.bg,
                      borderColor: palette.border,
                      color: palette.text,
                    },
                  ]}
                />
              </View>
            </>
          )}

          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={handleSaveNetwork}
              style={[styles.btn, { backgroundColor: palette.accent }]}
            >
              <Text style={[styles.btnText, { color: '#FFFFFF' }]}>
                保存网络设置
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              onPress={handleDetectClash}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.text }]}>
                识别 Clash 节点
              </Text>
            </TouchableOpacity>
          </View>

          {!!clashNode && (
            <Text style={{ fontSize: 12, color: palette.secondaryText }}>
              Clash 节点：{clashNode}
            </Text>
          )}

          <TouchableOpacity
            onPress={handleConnectivityCheck}
            disabled={checkingNet}
            style={[styles.btn, { backgroundColor: palette.surface }]}
          >
            <Text style={[styles.btnText, { color: palette.accent }]}>
              {checkingNet ? '站点连通性测试中…' : '运行站点连通性检测'}
            </Text>
          </TouchableOpacity>

          {Object.entries(checksMap).map(([site, status]) => (
            <Text
              key={site}
              style={{ fontSize: 11, color: palette.secondaryText }}
            >
              {site}: {status}
            </Text>
          ))}
        </View>

        {/* 5. Cache & Storage */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <Text style={[styles.cardTitle, { color: palette.text }]}>
            缓存与存储空间
          </Text>
          <Text style={[styles.infoLine, { color: palette.secondaryText }]}>
            网络缓存占用：{cacheSummary?.diskText ?? '计算中…'} · 小说缓存{' '}
            {cacheSummary?.books.length ?? 0} 本 · 漫画缓存{' '}
            {cacheSummary?.comics.length ?? 0} 部
          </Text>
          <View style={styles.rowBtns}>
            <TouchableOpacity
              onPress={() => handleClearCache()}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.danger }]}>
                清空全部离线缓存
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              onPress={() => {
                Alert.alert('清空搜索历史', '确定要清空全部搜索历史记录吗？', [
                  { text: '取消', style: 'cancel' },
                  {
                    text: '清空',
                    style: 'destructive',
                    onPress: async () => {
                      await callBridge('clearSearchHistory').catch(() => {});
                      showToast('已清空搜索历史');
                    },
                  },
                ]);
              }}
              style={[styles.btn, { backgroundColor: palette.surface }]}
            >
              <Text style={[styles.btnText, { color: palette.text }]}>
                清空搜索历史
              </Text>
            </TouchableOpacity>
          </View>
        </View>

        {/* 6. Developer Options & About (10-tap JM toggle) */}
        <View
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <View style={styles.switchRow}>
            <Text style={[styles.switchLabel, { color: palette.text }]}>
              开发者运行日志
            </Text>
            <Switch
              value={preferences['dev.enabled']}
              onValueChange={v => setPreference('dev.enabled', v)}
            />
          </View>
          <TouchableOpacity
            onPress={openDevLogs}
            style={[styles.btn, { backgroundColor: palette.surface }]}
          >
            <Text style={[styles.btnText, { color: palette.accent }]}>
              查看开发者日志
            </Text>
          </TouchableOpacity>
        </View>

        <TouchableOpacity
          onPress={handleAboutTap}
          activeOpacity={0.9}
          style={[
            styles.card,
            { backgroundColor: palette.card, borderColor: palette.border },
          ]}
        >
          <Text style={[styles.cardTitle, { color: palette.text }]}>
            关于 拾卷 Shijuan
          </Text>
          <Text style={[styles.infoLine, { color: palette.secondaryText }]}>
            版本 v5.01 · React Native (Hermes) + Swift 原生书源/翻页引擎
          </Text>
        </TouchableOpacity>
      </ScrollView>

      {/* Rule JSON Import Modal */}
      <Modal
        visible={ruleModalOpen}
        animationType={einkEnabled ? 'none' : 'slide'}
        onRequestClose={() => setRuleModalOpen(false)}
      >
        <View
          style={[
            styles.modalRoot,
            { backgroundColor: palette.bg, paddingTop: Math.max(14, safeInsets.top) },
          ]}
        >
          <View
            style={[styles.modalHeader, { borderBottomColor: palette.border }]}
          >
            <Text style={[styles.modalTitle, { color: palette.text }]}>
              导入自定义规则 JSON
            </Text>
            <TouchableOpacity onPress={() => setRuleModalOpen(false)}>
              <Text style={{ color: palette.accent, fontSize: 15 }}>取消</Text>
            </TouchableOpacity>
          </View>
          <View style={{ padding: 14, flex: 1, gap: 12 }}>
            <TextInput
              value={ruleJsonText}
              onChangeText={setRuleJsonText}
              multiline
              placeholder="在此粘贴 RuleSource JSON 数组或单条对象…"
              placeholderTextColor={palette.secondaryText}
              style={[
                styles.jsonArea,
                {
                  backgroundColor: palette.card,
                  borderColor: palette.border,
                  color: palette.text,
                },
              ]}
            />
            <View style={styles.rowBtns}>
              <TouchableOpacity
                onPress={() => handleImportRule(false)}
                style={[styles.btn, { backgroundColor: palette.accent }]}
              >
                <Text style={[styles.btnText, { color: '#FFFFFF' }]}>
                  导入全部规则
                </Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={() => handleImportRule(true)}
                style={[styles.btn, { backgroundColor: palette.surface }]}
              >
                <Text style={[styles.btnText, { color: palette.text }]}>
                  仅导入漫画规则
                </Text>
              </TouchableOpacity>
            </View>
          </View>
        </View>
      </Modal>

      {/* Dev Logs Modal */}
      <Modal
        visible={logsModalOpen}
        animationType={einkEnabled ? 'none' : 'slide'}
        onRequestClose={() => setLogsModalOpen(false)}
      >
        <View
          style={[
            styles.modalRoot,
            { backgroundColor: palette.bg, paddingTop: Math.max(14, safeInsets.top) },
          ]}
        >
          <View
            style={[styles.modalHeader, { borderBottomColor: palette.border }]}
          >
            <Text style={[styles.modalTitle, { color: palette.text }]}>
              运行日志
            </Text>
            <View style={{ flexDirection: 'row', gap: 14 }}>
              <TouchableOpacity
                onPress={() => Share.share({ message: devLogsText })}
              >
                <Text style={{ color: palette.accent, fontSize: 14 }}>分享</Text>
              </TouchableOpacity>
              <TouchableOpacity
                onPress={async () => {
                  await callBridge('clearDevLogs').catch(() => {});
                  setDevLogsText('日志已清空');
                }}
              >
                <Text style={{ color: palette.danger, fontSize: 14 }}>清空</Text>
              </TouchableOpacity>
              <TouchableOpacity onPress={() => setLogsModalOpen(false)}>
                <Text style={{ color: palette.accent, fontSize: 14 }}>关闭</Text>
              </TouchableOpacity>
            </View>
          </View>
          <ScrollView style={{ padding: 14 }}>
            <Text
              selectable
              style={{
                color: palette.text,
                fontSize: 11,
                fontFamily: 'Menlo',
                lineHeight: 16,
              }}
            >
              {devLogsText}
            </Text>
          </ScrollView>
        </View>
      </Modal>
    </DrawerShell>
  );
};

const styles = StyleSheet.create({
  scrollContent: { padding: 14, gap: 12 },
  card: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 12,
    padding: 14,
    gap: 10,
  },
  cardHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  cardTitle: { fontSize: 16, fontWeight: '700' },
  badge: { paddingHorizontal: 8, paddingVertical: 3, borderRadius: 6 },
  infoLine: { fontSize: 12, lineHeight: 18 },
  input: {
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 8,
    fontSize: 13,
  },
  inputHalf: {
    flex: 1,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 8,
    fontSize: 13,
  },
  rowBtns: { flexDirection: 'row', gap: 8 },
  btn: {
    flex: 1,
    paddingVertical: 10,
    borderRadius: 9,
    alignItems: 'center',
    justifyContent: 'center',
  },
  btnText: { fontSize: 13, fontWeight: '600' },
  smallAction: { paddingHorizontal: 12, paddingVertical: 6, borderRadius: 8 },
  progressBox: { padding: 9, borderRadius: 8 },
  checkBox: { padding: 10, borderRadius: 8, gap: 4 },
  switchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 10,
  },
  switchLabel: { fontSize: 13, flex: 1 },
  sourceRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingVertical: 4,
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
  jsonArea: {
    flex: 1,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 10,
    padding: 12,
    textAlignVertical: 'top',
    fontSize: 12,
  },
});
