// Around the style sheet and the script of a site (sites/): build.mjs puts them in. The rules of a page (CSP) do not hold for a sheet that is made in this way
import css from 'site/style.css';

const sheet = new CSSStyleSheet();
sheet.replaceSync(css);
const wear = () => document.adoptedStyleSheets.includes(sheet) || document.adoptedStyleSheets.push(sheet);
wear();
for (const event of ['DOMContentLoaded', 'load']) addEventListener(event, wear); // a page may set its own list
