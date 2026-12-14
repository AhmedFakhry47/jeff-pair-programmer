/**
 * Utility helper functions
 */

export const helpers = {
  // Check if running in browser or node
  checkEnvironment: () => {
    if (typeof window !== 'undefined') {
      console.log('Running in browser');
    } else if (typeof process !== 'undefined') {
      console.log('Running in Node.js');
    }
  },
  
  // Debounce function
  debounce: (func, wait) => {
    let timeout;
    return (...args) => {
      clearTimeout(timeout);
      timeout = setTimeout(() => func.apply(this, args), wait);
    };
  },
  
  // Throttle function
  throttle: (func, limit) => {
    let inThrottle;
    return (...args) => {
      if (!inThrottle) {
        func.apply(this, args);
        inThrottle = true;
        setTimeout(() => inThrottle = false, limit);
      }
    };
  }
};

export default helpers;
