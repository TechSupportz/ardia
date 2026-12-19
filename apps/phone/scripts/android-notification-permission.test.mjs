import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const repository = fileURLToPath(new URL("../../../", import.meta.url));
const postNotifications = "android.permission.POST_NOTIFICATIONS";
const appManifest = "apps/phone/android/app/src/main/AndroidManifest.xml";
const nativeModuleManifest = "packages/phone/android/src/main/AndroidManifest.xml";

function read(path) {
  return readFileSync(join(repository, path), "utf8");
}

function trackedAndroidFiles() {
  const listed = execFileSync("git", ["ls-files", "-z", "-co", "--exclude-standard", "--", "apps/phone/android", "packages/phone/android"], { cwd: repository, encoding: "utf8" });
  return listed.split("\0").filter((path) => path && !/\/src\/(test|androidTest)\//.test(path) && !path.includes("/build/") && !path.includes("/node_modules/"));
}

function shippedManifests() {
  return trackedAndroidFiles().filter((path) => path.endsWith("/AndroidManifest.xml"));
}

function allPermissionTags(manifest) {
  return manifest.match(/<uses-permission(?:-sdk-23)?\b[^>]*>/g) ?? [];
}

function permissionTags(manifest, name) {
  return allPermissionTags(manifest).filter((tag) => tag.includes(`android:name="${name}"`));
}

function stripsPostNotifications(manifest) {
  const removesEveryPermission = allPermissionTags(manifest).some((tag) => /tools:node=["']removeAll["']/.test(tag));
  return removesEveryPermission || permissionTags(manifest, postNotifications).some((tag) => /tools:node=["']remove["']|android:maxSdkVersion/.test(tag));
}

function gradleProperty(name) {
  const match = read("apps/phone/android/gradle.properties").match(new RegExp(`^${name.replace(/\./g, "\\.")}=(\\d+)$`, "m"));
  assert.ok(match, `apps/phone/android/gradle.properties has no ${name}`);
  return Number(match[1]);
}

test("the app targets Android 13 or later, where notifications need POST_NOTIFICATIONS declared", () => {
  assert.ok(gradleProperty("android.targetSdkVersion") >= 33);
});

for (const manifest of [appManifest, nativeModuleManifest]) {
  test(`${manifest} declares POST_NOTIFICATIONS for every Android version`, () => {
    const tags = permissionTags(read(manifest), postNotifications);
    assert.equal(tags.length, 1, `${manifest} must declare ${postNotifications} once, or Android greys out the app's notification switch in Settings (#8549)`);
    assert.doesNotMatch(tags[0], /android:maxSdkVersion|tools:node/);
  });
}

test("no shipped manifest strips POST_NOTIFICATIONS from the merged app manifest", () => {
  const manifests = shippedManifests();
  assert.ok(manifests.includes(appManifest), `expected the app manifest, found ${manifests.join(", ")}`);
  assert.ok(manifests.includes(nativeModuleManifest), `expected the native module manifest, found ${manifests.join(", ")}`);
  const stripping = manifests.filter((path) => stripsPostNotifications(read(path)));
  assert.deepEqual(stripping, []);
});

test("a removeAll marker on uses-permission counts as stripping POST_NOTIFICATIONS, named or not", () => {
  assert.equal(stripsPostNotifications('<manifest><uses-permission tools:node="removeAll" /></manifest>'), true);
  assert.equal(stripsPostNotifications("<manifest><uses-permission tools:node='removeAll'/></manifest>"), true);
  assert.equal(stripsPostNotifications('<manifest><uses-permission android:name="android.permission.CAMERA" tools:node="removeAll" /></manifest>'), true);
  assert.equal(stripsPostNotifications(`<manifest><uses-permission android:name="${postNotifications}" tools:node="remove" /></manifest>`), true);
  assert.equal(stripsPostNotifications(`<manifest><uses-permission android:name="${postNotifications}" android:maxSdkVersion="32" /></manifest>`), true);
  assert.equal(stripsPostNotifications('<manifest><uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" tools:node="remove" /></manifest>'), false);
  assert.equal(stripsPostNotifications(`<manifest><uses-permission android:name="${postNotifications}" /></manifest>`), false);
});

test("the Expo config never blocks POST_NOTIFICATIONS, so a prebuild keeps it", () => {
  const android = JSON.parse(read("apps/phone/app.json")).expo.android ?? {};
  assert.ok(!(android.blockedPermissions ?? []).includes(postNotifications));
  if (Array.isArray(android.permissions) && android.permissions.length > 0) assert.ok(android.permissions.includes(postNotifications));
});

test("every Android permission the phone's Kotlin asks for is declared in a manifest the app merges", () => {
  const sources = trackedAndroidFiles().filter((path) => /\.(kt|java)$/.test(path));
  assert.ok(sources.length > 50, `expected the phone's Android sources, found ${sources.length}`);
  const used = new Set(sources.flatMap((path) => [...read(path).matchAll(/Manifest\.permission\.([A-Z_]+)/g)].map((match) => `android.permission.${match[1]}`)));
  assert.ok(used.has(postNotifications));
  const declared = new Set(shippedManifests().flatMap((path) => [...read(path).matchAll(/<uses-permission\b[^>]*android:name="([^"]+)"[^>]*>/g)].filter((match) => !match[0].includes("tools:node")).map((match) => match[1])));
  assert.deepEqual([...used].filter((name) => !declared.has(name)).sort(), []);
});
