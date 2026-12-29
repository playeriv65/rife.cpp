// The engine in a frame with a video: the code of the extension as it is
import * as content from '../extension/content.js';
import { app } from './app.js';

app.content = content;
void content.start();
