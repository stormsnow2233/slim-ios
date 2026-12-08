import React, { useRef, useState } from 'react';
import {
  PanResponder,
  StyleSheet,
  Text,
  View,
  type LayoutChangeEvent,
} from 'react-native';
import { callBridge } from '../native/bridge';
import { useApp } from '../context/AppContext';

interface Props {
  currentPage: number;
  totalPages: number;
  onJump: (targetPage: number) => void;
  textColor?: string;
}

export const StepHapticSlider: React.FC<Props> = ({
  currentPage,
  totalPages,
  onJump,
  textColor,
}) => {
  const { palette, preferences } = useApp();
  const [draggingPage, setDraggingPage] = useState<number | null>(null);
  const trackWidth = useRef(1);
  const lastStep = useRef(currentPage);
  const einkEnabled = preferences['eink.enabled'];

  const safeTotal = Math.max(1, totalPages);
  const maxIndex = Math.max(1, safeTotal - 1);
  const displayIndex = draggingPage ?? Math.min(Math.max(0, currentPage), safeTotal - 1);
  const progress = safeTotal <= 1 ? 0 : displayIndex / maxIndex;

  const liveRef = useRef({
    totalPages,
    safeTotal,
    maxIndex,
    einkEnabled,
    onJump,
  });
  liveRef.current = {
    totalPages,
    safeTotal,
    maxIndex,
    einkEnabled,
    onJump,
  };

  const pageFromX = (x: number): number => {
    const { safeTotal: total, maxIndex: maxIdx } = liveRef.current;
    const clamped = Math.min(Math.max(0, x), trackWidth.current);
    const ratio = clamped / Math.max(1, trackWidth.current);
    return Math.min(Math.max(0, Math.round(ratio * maxIdx)), total - 1);
  };

  const panResponder = useRef(
    PanResponder.create({
      onStartShouldSetPanResponder: () => liveRef.current.totalPages > 1,
      onMoveShouldSetPanResponder: () => liveRef.current.totalPages > 1,
      onPanResponderGrant: evt => {
        const next = pageFromX(evt.nativeEvent.locationX);
        lastStep.current = next;
        setDraggingPage(next);
      },
      onPanResponderMove: evt => {
        const next = pageFromX(evt.nativeEvent.locationX);
        setDraggingPage(next);
        if (next !== lastStep.current) {
          lastStep.current = next;
          if (!liveRef.current.einkEnabled) {
            callBridge('triggerHaptic').catch(() => {});
          }
        }
      },
      onPanResponderRelease: evt => {
        const next = pageFromX(evt.nativeEvent.locationX);
        setDraggingPage(null);
        liveRef.current.onJump(next);
      },
      onPanResponderTerminate: () => {
        setDraggingPage(null);
      },
    }),
  ).current;

  const onTrackLayout = (e: LayoutChangeEvent) => {
    trackWidth.current = Math.max(1, e.nativeEvent.layout.width);
  };

  return (
    <View style={styles.row}>
      <Text
        style={[
          styles.label,
          { color: textColor || palette.secondaryText },
        ]}
      >
        {displayIndex + 1} / {safeTotal}
      </Text>
      <View
        style={styles.trackArea}
        onLayout={onTrackLayout}
        {...panResponder.panHandlers}
      >
        <View style={[styles.trackBg, { backgroundColor: palette.border }]}>
          <View
            style={[
              styles.trackFill,
              {
                width: `${Math.round(progress * 100)}%`,
                backgroundColor: palette.accent,
              },
            ]}
          />
        </View>
        <View
          pointerEvents="none"
          style={[
            styles.thumb,
            {
              left: `${Math.min(100, Math.max(0, progress * 100))}%`,
              backgroundColor: palette.card,
              borderColor: palette.accent,
            },
          ]}
        />
      </View>
    </View>
  );
};

const styles = StyleSheet.create({
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
  },
  label: {
    fontSize: 12,
    fontVariant: ['tabular-nums'],
    minWidth: 56,
    fontWeight: '600',
  },
  trackArea: {
    flex: 1,
    height: 32,
    justifyContent: 'center',
  },
  trackBg: {
    height: 4,
    borderRadius: 2,
    overflow: 'hidden',
  },
  trackFill: {
    height: '100%',
  },
  thumb: {
    position: 'absolute',
    width: 18,
    height: 18,
    marginLeft: -9,
    borderRadius: 9,
    borderWidth: 2,
  },
});
