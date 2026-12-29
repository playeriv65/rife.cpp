# Sites

`sites.json` has the sites of the browser's first page in their order. No part of this knows of Android.

| field             |                                                                                                                                                                                                        |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `name`, `chinese` | the second one where people in China know it by another name                                                                                                                                           |
| `address`         | what opens                                                                                                                                                                                             |
| `desktop`         | `true`: the page for computers, where the one for phones only leads to an app                                                                                                                          |
| `folder`, `hosts` | a folder beside this file with a `style.css` and, if that is not enough, a `script.js`; they are used on these hosts (`example.com`, `*.example.com`) and only on the kind of page that `desktop` says |

What belongs into a folder: that a page fits the window, and that nothing stands in the way of a video, such as a request to open an app. What does not: advertisements, logins, payments and everything that the site says stay as they are.
