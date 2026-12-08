import { requireNativeComponent, type ViewProps } from 'react-native';

export interface CurlPageSliceProp {
  kind: 'text' | 'image';
  text?: string;
  uri?: string;
}

export interface ShijuanCurlPagerProps extends ViewProps {
  pages: CurlPageSliceProp[];
  currentPage: number;
  paperColorHex: string;
  textColorHex: string;
  fontSize?: number;
  lineSpacing?: number;
  isComic?: boolean;
  isJM?: boolean;
  referer?: string;
  hasNextBoundary?: boolean;
  nextBoundaryTitle?: string;
  onPageChanged?: (event: { nativeEvent: { page: number } }) => void;
  onBoundaryReached?: (event: { nativeEvent: { delta: number } }) => void;
  onCenterTap?: () => void;
  onPreviewImage?: (event: { nativeEvent: { uri: string } }) => void;
}

export interface ShijuanZoomImageProps extends ViewProps {
  uri: string;
  referer?: string;
  isJM?: boolean;
  zoomEnabled?: boolean;
  fillWidth?: boolean;
}

export const ShijuanCurlPager =
  requireNativeComponent<ShijuanCurlPagerProps>('ShijuanCurlPager');

export const ShijuanZoomImage =
  requireNativeComponent<ShijuanZoomImageProps>('ShijuanZoomImage');
