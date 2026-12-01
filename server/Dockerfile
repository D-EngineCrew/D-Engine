FROM node:22-alpine
WORKDIR /app
COPY package.json server.js panel.html ./
ENV PORT=7777 DATA_DIR=/data
VOLUME /data
EXPOSE 7777
CMD ["node", "server.js"]
