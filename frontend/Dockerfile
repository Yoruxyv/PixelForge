# syntax=docker/dockerfile:1

FROM node:24.19.0-alpine3.24 AS build

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci

COPY . .

ARG VITE_API_BASE_URL=/api
ARG VITE_TURNSTILE_SITE_KEY=
ARG VITE_DEBUG_API=false

ENV VITE_API_BASE_URL=${VITE_API_BASE_URL} \
    VITE_TURNSTILE_SITE_KEY=${VITE_TURNSTILE_SITE_KEY} \
    VITE_DEBUG_API=${VITE_DEBUG_API}

ARG ASSET_REVISION=
RUN if [ -n "$ASSET_REVISION" ]; then \
      npm run build -- --assetsDir "assets/$ASSET_REVISION"; \
    else npm run build; fi

FROM nginx:1.30.9-alpine3.24 AS runtime

RUN rm /etc/nginx/conf.d/default.conf
COPY --chmod=0644 nginx.conf /etc/nginx/nginx.conf
COPY --from=build --chown=nginx:nginx /app/dist /usr/share/nginx/html

USER nginx

EXPOSE 8080

CMD ["nginx", "-g", "daemon off;"]
