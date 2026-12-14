/**
 * Tests for helper utilities
 */

import { helpers } from './helpers';

describe('helpers', () => {
  describe('debounce', () => {
    test('should debounce function calls', () => {
      const calls = [];
      const func = (count) => calls.push(count);
      const debounced = helpers.debounce(func, 100);
      
      debounced(1);
      debounced(2);
      debounced(3);
      
      // Only last call should be executed after debounce
      setTimeout(() => {
        expect(calls).toEqual([3]);
      }, 150);
    });
  });
});
