FROM node:22-bookworm-slim

WORKDIR /app
ENV NODE_ENV=production
ENV PUPPETEER_SKIP_DOWNLOAD=true

RUN apt-get update && apt-get install -y --no-install-recommends \
    openssl \
    ca-certificates \
    curl \
    python3 \
    make \
    g++ \
    && rm -rf /var/lib/apt/lists/*

COPY package*.json ./
COPY nest-cli.json tsconfig*.json ./
COPY prisma ./prisma/
COPY packages ./packages/

# Cài đặt runtime dependencies và biên dịch bcrypt cho Linux
RUN npm ci --omit=dev --ignore-scripts && \
    npm rebuild bcrypt && \
    npx prisma generate && \
    apt-get purge -y python3 make g++ && \
    apt-get autoremove -y && \
    npm cache clean --force && \
    rm -rf /root/.npm /tmp/*

# Copy dist đã build
COPY dist ./dist
COPY packages/api-types/dist ./packages/api-types/dist

EXPOSE 3000

CMD ["node", "dist/apps/api/src/main.js"]
