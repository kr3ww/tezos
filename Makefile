.PHONY: all
all:docker-image



.PHONY: docker-image
docker-image:
	@./scripts/create_docker_image.sh
