docker run -d --name sportstarr \
  -p 8989:8989 \
  -v ./sportstarr/config:/config \
  -v ./sportstarr/downloads:/downloads \
  -v ./sportstarr/library:/tv \
  sportstarr:dev
