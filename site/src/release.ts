/** The newest release, as CI described it (tool/release.py). Null before the first one. */
export interface Download {
  name: string;
  size: number;
  sha256: string;
}
export interface Release {
  version: string;
  date: string;
  files: Partial<Record<'windows' | 'android' | 'android-old', Download>>;
}

const latest = 'https://github.com/blokzdev/paddlefish/releases/latest/download';

async function find(): Promise<Release | null> {
  // To see the site before or after a release: RELEASE=none, or RELEASE="$(cat sample.json)".
  const pretend = process.env.RELEASE;
  if (pretend) return pretend === 'none' ? null : JSON.parse(pretend);
  const answer = await fetch(`${latest}/release.json`);
  if (answer.status === 404) return null;
  // Better no new site than one that says there is nothing to download.
  if (!answer.ok) throw new Error(`GitHub answered ${answer.status} when asked for the release.`);
  return answer.json();
}

export const release = await find();
export const link = (file: Download) => `${latest}/${file.name}`;
export const megabytes = (file: Download) => `${Math.round(file.size / 1e6)} MB`;
export const day = (date: string) =>
  new Date(date).toLocaleDateString('en-US', { dateStyle: 'long', timeZone: 'UTC' });
