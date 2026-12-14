/**
 * Main entry point for the application
 */

// Import components
import { Components } from './components';

// Import utilities
import { helpers } from './utils';

// Initialize application
function init() {
  console.log('Initializing application...');
  
  // Verify environment
  helpers.checkEnvironment();
  
  console.log('Application initialized!');
}

// Export for testing
export { Components, helpers, init };

// Run if called directly
if (require.main === module) {
  init();
}
