/**
 * Jest test setup
 */

// Mock environment variables
process.env.NODE_ENV = 'test';

// Clear console before each test
beforeEach(() => {
  console.log = jest.fn();
});

// Clear console after each test
afterEach(() => {
  console.log.mockRestore();
});
