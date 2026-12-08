import React, { useEffect, useState } from 'react';
import { Image, StyleSheet, Text, View, type ImageStyle, type StyleProp, type ViewStyle } from 'react-native';
import { callBridge } from '../native/bridge';
import { useApp } from '../context/AppContext';

interface Props {
  url?: string | null;
  referer?: string;
  isJM?: boolean;
  title?: string;
  style?: StyleProp<ViewStyle>;
  imageStyle?: StyleProp<ImageStyle>;
  aspectRatio?: number;
  resizeMode?: 'cover' | 'contain';
}

export const CachedImage: React.FC<Props> = ({
  url,
  referer,
  isJM = false,
  title = '',
  style,
  imageStyle,
  aspectRatio = 0.71,
  resizeMode = 'cover',
}) => {
  const { palette } = useApp();
  const [localUri, setLocalUri] = useState<string>('');

  useEffect(() => {
    let alive = true;
    const raw = (url || '').trim();
    if (!raw) {
      setLocalUri('');
      return;
    }
    if (raw.startsWith('file://')) {
      setLocalUri(raw);
      return;
    }
    callBridge<{ uri: string }>('resolveImage', {
      kind: 'cover',
      url: raw,
      referer: referer || '',
      isJM,
    })
      .then(res => {
        if (alive && res?.uri) {
          setLocalUri(res.uri);
        }
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [url, referer, isJM]);

  return (
    <View
      style={[
        styles.box,
        {
          aspectRatio,
          backgroundColor: palette.isEink
            ? palette.surface
            : `${palette.accent}1F`,
        },
        style,
      ]}
    >
      {localUri ? (
        <Image
          source={{ uri: localUri }}
          style={[styles.img, imageStyle]}
          resizeMode={resizeMode}
        />
      ) : (
        <Text
          numberOfLines={3}
          style={[styles.fallback, { color: palette.secondaryText }]}
        >
          {title || '拾卷'}
        </Text>
      )}
    </View>
  );
};

const styles = StyleSheet.create({
  box: {
    borderRadius: 9,
    overflow: 'hidden',
    alignItems: 'center',
    justifyContent: 'center',
  },
  img: {
    width: '100%',
    height: '100%',
  },
  fallback: {
    fontSize: 12,
    fontWeight: '600',
    textAlign: 'center',
    paddingHorizontal: 6,
  },
});
