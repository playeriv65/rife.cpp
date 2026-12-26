// In the pages of the sites that the user has chosen (background.js registers it for them)
void import(chrome.runtime.getURL('content.js')).then((content) => content.watch());
