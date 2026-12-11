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
      bg: '#121110',
      card: '#1D1B19',
      surface: '#2A2622',
      text: '#EDE6DC',
      secondaryText: '#A89F95',
      accent: '#D27D5E',
      border: '#342F2A',
      pillGreenBg: 'rgba(76, 122, 84, 0.22)',
      pillGreenText: '#8CE09A',
      pillAccentBg: 'rgba(210, 125, 94, 0.20)',
      danger: '#E57373',
      orangeBanner: 'rgba(210, 125, 94, 0.22)',
    };
  }

  return {
    isDark: false,
    isEink: false,
    bg: '#F8F3EA',
    card: '#FFFDF9',
    surface: '#EDE4D3',
    text: '#1C1714',
    secondaryText: '#72665E',
    accent: '#9C4A2F',
    border: '#E5DCCD',
    pillGreenBg: 'rgba(76, 122, 84, 0.14)',
    pillGreenText: '#3A6B42',
    pillAccentBg: 'rgba(156, 74, 47, 0.14)',
    danger: '#B3261E',
    orangeBanner: 'rgba(156, 74, 47, 0.14)',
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
