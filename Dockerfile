FROM node:24.19.0-bookworm-slim AS build
WORKDIR /app
RUN npm install --global pnpm@11.4.0
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml tsconfig.json ./
COPY service ./service
COPY worker ./worker
COPY scripts ./scripts
COPY tests ./tests
RUN pnpm install --frozen-lockfile && pnpm build && pnpm prune --prod

FROM node:24.19.0-bookworm-slim
WORKDIR /app
ENV NODE_ENV=production BOJI_DATA_DIR=/data BOJI_HOST=0.0.0.0 BOJI_PORT=8787
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/dist ./dist
COPY --chown=node:node package.json ./
USER node
EXPOSE 8787
HEALTHCHECK --interval=30s --timeout=5s CMD node --input-type=module -e "const r=await fetch('http://127.0.0.1:8787/health'); if(!r.ok)process.exit(1)"
CMD ["node","dist/service/main.js"]
