const { jestConfig } = require('@salesforce/sfdx-lwc-jest/config');

module.exports = {
    ...jestConfig,
    modulePathIgnorePatterns: ['<rootDir>/.localdevserver', '<rootDir>/backups'],
    testPathIgnorePatterns: ['/node_modules/', '<rootDir>/backups/'],
    // CSS-only module shared by the Nexora components (no JS file, so Jest needs the path)
    moduleNameMapper: {
        '^c/nexoraTheme$': '<rootDir>/force-app/main/default/lwc/nexoraTheme/nexoraTheme.css',
        '^c/nxStyles$': '<rootDir>/force-app/main/default/lwc/nxStyles/nxStyles.css'
    }
};
