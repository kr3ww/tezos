function error(code, message, id) {
  return {
    jsonrpc: "2.0",
    error: {code: code, message: message},
    id: id
  }
}

function handleRequest(r) {
  let requests;

  if (r.uri == '/') {
    try {
      requests = JSON.parse(r.requestText);
    } catch (e) {
      r.return(400, JSON.stringify(error(-32600, "Invalid Request")))
      return;
    }

    if (!Array.isArray(requests)) {
      // only one element, we forward to one server
      r.subrequest('/forward/', {
        method: r.method,
        body: r.requestText,
      }).then(reply => {
        r.return(reply.status, reply.responseText);
        return;
      })
    } else {
      // it’s an arry, so we dispatch the requests to each servers
      let responses = [];
      let completed = 0;

      requests.forEach((request, index) => {
        r.subrequest('/forward/', {
          method: r.method,
          body: JSON.stringify(request),
        }).then(reply => {
          responses.push(JSON.parse(reply.responseText));
          completed++;

          if (completed == requests.length) {
            r.return(200, JSON.stringify(responses))
          }
        })
      });
    }
  } else {
      r.subrequest('/forward' + r.uri, {
        method: r.method,
        body: r.requestText,
      }).then(reply => {
        r.return(reply.status, reply.responseText);
        return;
      })
  }
}

export default {handleRequest};
