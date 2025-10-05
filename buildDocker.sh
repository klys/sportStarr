# build (you can override REF to a tag/branch if you want)
docker build -t sportstarr:dev --build-arg REF=develop .

# run
#docker run -d --name sportstarr \
#  -p 8989:8989 \
#  -v /path/to/config:/config \
#  -v /path/to/downloads:/downloads \
#  -v /path/to/library:/tv \
#  sportstarr:dev
