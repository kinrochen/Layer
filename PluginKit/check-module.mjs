// Syntax + export table only. Never evaluate the submitted module, even in a VM.
import { SourceTextModule } from "node:vm";
import { readFileSync } from "node:fs";

try {
  const source = readFileSync(0, "utf8");
  const mod = new SourceTextModule(source, { identifier: "main.js" });
  await mod.link(() => { throw new Error("v1 只接收单文件模块，请先打包所有静态依赖"); });
  const names = Object.getOwnPropertyNames(mod.namespace).sort();
  if (names.length !== 3 || names[0] !== "mount" || names[1] !== "unmount" || names[2] !== "update") {
    throw new Error("必须且只能导出 mount、update、unmount，当前为 " + (names.join("、") || "空"));
  }
} catch (error) {
  console.error(String(error.message).slice(0, 300));
  process.exitCode = 1;
}
