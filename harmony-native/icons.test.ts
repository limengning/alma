import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const harmonyRoot = dirname(fileURLToPath(import.meta.url));
const repoRoot = dirname(harmonyRoot);
const brandIcon = readFileSync(
    join(repoRoot, "android-native/app/src/main/res/drawable-nodpi/app_icon_display.png"),
);
const harmonyIcons = [
    join(harmonyRoot, "AppScope/resources/base/media/app_icon.png"),
    join(harmonyRoot, "entry/src/main/resources/base/media/icon.png"),
].map((path) => readFileSync(path));

function pngSize(buffer: Buffer): { width: number; height: number } {
    expect(buffer.subarray(0, 8)).toEqual(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
    expect(buffer.readUInt32BE(8)).toBe(13);
    expect(buffer.toString("ascii", 12, 16)).toBe("IHDR");
    return { width: buffer.readUInt32BE(16), height: buffer.readUInt32BE(20) };
}

test("HarmonyOS uses the shared brand icon", () => {
    const { width, height } = pngSize(brandIcon);
    expect(width).toBe(1024);
    expect(height).toBe(1024);
    for (const icon of harmonyIcons) {
        expect(icon).toEqual(brandIcon);
    }
});
