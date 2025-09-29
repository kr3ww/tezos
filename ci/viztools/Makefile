


OUTPUT="pipeline"

merge-train:
	${PWD}/ci/viztools/gitlab-ci-to-dot.py "${PWD}/.gitlab/ci/pipelines/merge_train.yml" > pipeline.dot
	dot -Tpng ${OUTPUT}.dot -o ${OUTPUT}.png
	open ${OUTPUT}.png
