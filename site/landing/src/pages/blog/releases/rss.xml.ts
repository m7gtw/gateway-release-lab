import { COPY } from "../../../copy";
import { listed } from "../../../blog/posts";
import { rssResponse } from "../../../blog/feeds";

const t = COPY.blog;
export const GET = async () =>
  rssResponse({ origin: "https://m7gtw-gateway-staging.pages.dev", title: t.releasesTitle, description: t.description, home: "/blog/", self: "/blog/releases/rss.xml", posts: (await listed()).filter((l) => l.post.data.category === "release").map((l) => l.post) });
