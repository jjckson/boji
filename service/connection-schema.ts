import { z } from 'zod';
import { idSchema } from './schema.js';

// Invitations contain short-lived pairing material only; never a client bearer token.
export const invitationSchema = z.object({
  version:z.literal(1), serviceName:z.string().min(1).max(100),
  baseURL:z.string().max(500).transform((value,context)=>{
    try {
      const url=new URL(value);
      if(url.username||url.password||url.search||url.hash||url.pathname!=='/' ||
         !(url.protocol==='https:' || url.protocol==='http:' && (url.hostname==='localhost'||url.hostname==='127.0.0.1'||url.hostname.endsWith('.local')))) throw new Error();
      return url.origin;
    } catch {
      context.addIssue({code:z.ZodIssueCode.custom,message:'服务器地址需要 HTTPS；本地调试仅支持 localhost 或 .local。'});
      return z.NEVER;
    }
  }),
  code:z.string().min(1).max(200), expiresAt:z.string().datetime(),
});
export const pairSchema=z.object({code:z.string().min(1).max(200),nonce:z.string().regex(/^[A-Za-z0-9_-]{32,128}$/).optional(),deviceKind:z.literal('phone').optional()});
export const receiptItemSchema=z.object({recordID:idSchema,version:z.number().int().positive()}).strict();
export const receiptBatchSchema=z.object({receipts:z.array(receiptItemSchema).min(1).max(100)}).strict();
export const deliveryQuerySchema=receiptItemSchema.extend({deviceID:idSchema.optional()});
export function invitationURL(value:z.input<typeof invitationSchema>) {
  const invitation=invitationSchema.parse(value);
  return 'boji://connect?invite='+Buffer.from(JSON.stringify(invitation)).toString('base64url');
}
