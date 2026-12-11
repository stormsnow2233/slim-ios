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
  const [loadFailed, setLoadFailed] = useState(false);

  useEffect(() => {
    let alive = true;
    setLoadFailed(false);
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
        if (!alive) return;
        if (res?.uri) {
          setLocalUri(res.uri);
        } else {
          setLocalUri(raw);
        }
      })
      .catch(() => {
        if (alive) setLocalUri(raw);
      });
    return () => {
      alive = false;
    };
  }, [url, referer, isJM]);

  const imageSource =
    localUri && !loadFailed
      ? localUri.startsWith('http') && referer
        ? { uri: localUri, headers: { Referer: referer } }
        : { uri: localUri }
      : null;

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
      {imageSource ? (
        <Image
          source={imageSource}
          style={[styles.img, imageStyle]}
          resizeMode={resizeMode}
          onError={() => {
            const raw = (url || '').trim();
            if (localUri && localUri.startsWith('file://') && raw.startsWith('http')) {
              setLocalUri(raw);
            } else {
              setLoadFailed(true);
            }
          }}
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
