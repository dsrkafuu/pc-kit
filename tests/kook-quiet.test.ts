import { expect, test } from 'bun:test';

import { filterVoiceOffers, quietAds } from '../windows/kook-quiet/kook-patcher.cjs';
import { filterTools } from '../windows/kook-quiet/settings-panel.cjs';

test('each ad control affects only its own placements and leaves manual activity links intact', async () => {
  const placements = {
    banners: [2, 3],
    roomAds: [4, 5],
    splash: [6],
    shopPopup: [7],
    otherAds: [9, 10, 11, 13],
    serverPromo: [24],
  };
  for (const [key, positions] of Object.entries(placements)) {
    for (const position of positions) {
      const urls =
        position === 24
          ? ['/api/v3/ad/list']
          : ['/api/v3/ad-placement/list', '/v3/ad-placement/list'];
      for (const url of urls) {
        const expected = position === 24 ? { code: 0, data: { items: [] } } : { code: 0, data: [] };
        expect(await quietAds(url, { position }, (name) => name === key)).toEqual(expected);
        expect(quietAds(url, { position }, (name) => name !== key)).toBeUndefined();
        expect(quietAds(url, { position, promotion_code: 'manual' }, () => true)).toBeUndefined();
      }
    }
  }
  expect(quietAds('/api/v3/ad-placement/list', { position: 99 }, () => true)).toBeUndefined();
  expect(quietAds('/api/v3/channel/view', { position: 6 }, () => true)).toBeUndefined();
});

test('voice panel keeps active tasks, rewards and sharing controls', () => {
  const tasks = [2, 3, 4, 8].map((status) => ({ status }));
  expect(filterVoiceOffers({ data: tasks }).data).toEqual(tasks.slice(1));
  const tools = [{ id: 1 }, { id: '2' }, { id: 0 }];
  const result = filterTools({ data: { pin_tools: tools, game_info: { id: 2 } } });
  expect(result.data).toEqual({ pin_tools: [tools[0], tools[2]], game_info: { id: 2 } });
  expect(tools).toHaveLength(3);
});
