var SharePage = function() {};

SharePage.prototype = {
  run: function(parameters) {
    var url = document.URL;
    var oversized = url.length > 8192;
    parameters.completionFunction({ url: oversized ? "" : url, oversized: oversized, title: document.title.slice(0, 2048) });
  },
  finalize: function(parameters) {}
};

var ExtensionPreprocessingJS = new SharePage();
