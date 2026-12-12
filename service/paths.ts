import { homedir } from 'node:os';
import { resolve } from 'node:path';
export const runtimeRoot=resolve(process.env.BOJI_RUNTIME_DIR??(process.platform==='darwin'?resolve(homedir(),'Library/Application Support/Boji'):'runtime'));
export const dataRoot=resolve(process.env.BOJI_DATA_DIR??resolve(runtimeRoot,'data'));
