import type { AppPreferences } from '../types/shijuan';

export interface AppPalette {
  isDark: boolean;
  isEink: boolean;
  bg: string;
  card: string;
  surface: string;
  text: string;
  secondaryText: string;
  accent: string;
  border: string;
  pillGreenBg: string;
  pillGreenText: string;
  pillAccentBg: string;
  danger: string;
  orangeBanner: string;
}

export function getAppPalette(
  systemDark: boolean,
  prefs: AppPreferences,
): AppPalette {
  const isEink = prefs['eink.enabled'];
  if (isEink) {
    const darkPaper = prefs['eink.panel'] === 'oled' || prefs['eink.lcdDark'];
    return darkPaper
      ? {
          isDark: true,
          isEink: true,
          bg: '#000000',
          card: '#000000',
          surface: '#111111',
          text: '#E0E0E0',
          secondaryText: '#9E9E9E',
          accent: '#E0E0E0',
          border: '#2E2E2E',
          pillGreenBg: '#1B3821',
          pillGreenText: '#8CE09A',
          pillAccentBg: '#222222',
          danger: '#FF6B6B',
          orangeBanner: '#1A140B',
        }
      : {
          isDark: false,
          isEink: true,
          bg: '#FFFFFF',
          card: '#FFFFFF',
          surface: '#F4F4F4',
          text: '#000000',
          secondaryText: '#555555',
          accent: '#000000',
          border: '#D4D4D4',
          pillGreenBg: '#E6F4EA',
          pillGreenText: '#1E7E34',
          pillAccentBg: '#EAEAEA',
          danger: '#C62828',
          orangeBanner: '#FFF3E0',
        };
  }

  if (systemDark) {
    return {
      isDark: true,
      isEink: false,
      bg: '#000000',
      card: '#1C1C1E',
      surface: '#2C2C2E',
      text: '#FFFFFF',
      secondaryText: '#98989F',
      accent: '#0A84FF',
      border: '#38383A',
      pillGreenBg: 'rgba(48, 209, 88, 0.18)',
      pillGreenText: '#30D158',
      pillAccentBg: 'rgba(10, 132, 255, 0.18)',
      danger: '#FF453A',
      orangeBanner: 'rgba(255, 159, 10, 0.20)',
    };
  }

  return {
    isDark: false,
    isEink: false,
    bg: '#F2F2F7',
    card: '#FFFFFF',
    surface: '#E5E5EA',
    text: '#000000',
    secondaryText: '#6E6E73',
    accent: '#007AFF',
    border: '#D1D1D6',
    pillGreenBg: 'rgba(52, 199, 89, 0.16)',
    pillGreenText: '#248A3D',
    pillAccentBg: 'rgba(0, 122, 255, 0.14)',
    danger: '#FF3B30',
    orangeBanner: 'rgba(255, 149, 0, 0.16)',
  };
}

export function getReaderColors(
  systemDark: boolean,
  prefs: AppPreferences,
): { bgHex: string; fgHex: string } {
  if (prefs['eink.enabled']) {
    const darkPaper = prefs['eink.panel'] === 'oled' || prefs['eink.lcdDark'];
    return { bgHex: darkPaper ? '#000000' : '#FFFFFF', fgHex: darkPaper ? '#E0E0E0' : '#000000' };
  }
  switch (prefs['reader.theme']) {
    case 1:
      return { bgHex: '#F5E8C7', fgHex: '#000000' };
    case 2:
      return { bgHex: '#000000', fgHex: '#FFFFFF' };
    default:
      return systemDark
        ? { bgHex: '#000000', fgHex: '#FFFFFF' }
        : { bgHex: '#FFFFFF', fgHex: '#000000' };
  }
}
